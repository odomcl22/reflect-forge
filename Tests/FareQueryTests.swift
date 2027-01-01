import Foundation

// Offline contract tests. All times, prices and flight numbers are fixtures.
// swiftc -warnings-as-errors -target arm64-apple-macos14.0 Sources/Fare{Query,Receipt}.swift Tests/FareQueryTests.swift -o /tmp/forge-fare-tests
@main struct FareQueryTests {
    typealias Row = [String:Any]
    struct Failure:LocalizedError {
        let message:String
        var errorDescription:String? {message}
    }
    static func check(_ ok:Bool,_ message:String)throws{
        if !ok {throw Failure(message:message)}
    }
    static func rejects<T>(_ name:String,_ block:()throws->T)throws{
        do {_=try block()} catch is FareError {return}
        throw Failure(message:"Unexpectedly accepted "+name)
    }
    static func screen(_ state:String,_ fields:Row=[:])throws->FareScreen{
        let object=fields.merging(["state":state]){_,v in v}
        return try JSONDecoder().decode(FareScreen.self,from:JSONSerialization.data(withJSONObject:object))
    }
    static func main(){
        do {try test()}
        catch {print("FAIL",error.localizedDescription);exit(1)}
    }
    static func test()throws{
        let now=FareQuery.calendar("yyyy-MM-dd").date(from:"2027-02-25")!
        func parse(_ goal:String)throws->FareQuery{try FareQuery.parse(goal,now:now)}
        let goal="Find the cheapest Etihad flight from JFK to BKK 2027-03-09 to 2027-03-16"
        let query=try parse("/fare "+goal+", one adult, round-trip economy in USD")
        try check(query==FareQuery(from:"JFK",to:"BKK",start:"2027-03-09",end:"2027-03-16"),"ISO parse")
        try check(parse("Etihad from New York City to Bangkok March 9 to March 16, 2027")==query,"City names and common year")
        try check(parse("etihad jfk to bkk Mar 9 2027 to Mar 16 2027")==query,"Case and date spelling")
        let url=URLComponents(url:query.address,resolvingAgainstBaseURL:false)!
        let fields=Dictionary(uniqueKeysWithValues:(url.queryItems ?? []).map{($0.name,$0.value ?? "")})
        try check(url.scheme=="https" && url.host=="digital.etihad.com" && url.path=="/book/search","Unexpected airline URL")
        let expected=["B_LOCATION":"JFK","E_LOCATION":"BKK","TRAVELERS":"ADT","CABIN":"E","TRIP_TYPE":"R",
                      "DATE_1":"202703090000","DATE_2":"202703160000"]
        try check(expected.allSatisfy{fields[$0.key]==$0.value},"Unexpected search parameters")
        for bad in ["","JFK BKK 2027-03-09 2027-03-16","Etihad JFK JFK 2027-03-09 2027-03-16",
                    "Etihad JFK BKK ORD 2027-03-09 2027-03-16","Etihad JFK BKK March 9 to March 16",
                    "Etihad JFK BKK 2027-02-29 2027-03-16","Etihad JFK BKK 2027-02-24 2027-03-16",
                    "Etihad JFK BKK 2027-03-16 2027-03-16","Etihad JFK BKK 2027-03-16 2027-03-09",
                    goal+" 2027-03-17",goal+String(repeating:" ",count:1201)] {
            try rejects(String(bad.prefix(80))){try parse(bad)}
        }
        for extra in ["one-way","oneway","multi-city","first class","business","premium economy","2 passengers",
                      "three adults","two tickets","four adults","two passengers","infants","2 kids","child","CAD","EUR","THB","JPY"] {
            try rejects(extra){try parse(goal+" "+extra)}
        }
        print("PASS query, itinerary, round-trip economy and passenger restrictions")

        let out:Row=["id":"a","origin":"JFK","destination":"BKK","flights":["EY901","EY902"],"minutes":1210,
                     "stops":1,"days":1,"departure":"08:30","arrival":"16:40","usd":529]
        let back:Row=["id":"b","origin":"BKK","destination":"JFK","flights":["EY903","EY904"],"minutes":1400,
                      "stops":1,"days":1,"departure":"19:30","arrival":"07:50","usd":477]
        func changed(_ base:Row,_ values:Row)->Row{base.merging(values){_,new in new}}
        func choices(_ cards:[Row],date:String="09 Mar 2027",min:Double=528.69)throws->[FareOffer]{
            try screen("outbound",["offers":cards,"date":date,"minUSD":min]).choices(query,out:true)
        }
        let slow=changed(out,["id":"slow","minutes":1320,"flights":["EY911","EY912"]])
        let initial=try screen("outbound",["offers":[out,slow],"more":false])
        let revised=try screen("outbound",["offers":[out,changed(slow,["usd":565])],"more":true])
        let fresh=try screen("outbound",["offers":[out,slow],"more":true])
        let reduced=try screen("outbound",["offers":[out],"more":true])
        let inboundScreen=try screen("return",["offers":[back],"more":false])
        func stable(_ original:FareScreen,_ prior:FareScreen,_ seen:FareScreen,_ elapsed:Double=1,_ details:Bool=true)->Bool {
            seen.stableForSelection(after:prior,original:original,openingDetails:details,elapsed:elapsed)
        }
        try check(!stable(initial,initial,initial,11.9),"First wave was still provisional")
        try check(!stable(initial,initial,revised),"One changed probe is insufficient")
        try check(stable(initial,revised,revised),"Same-size replacement with matching recheck")
        try check(stable(initial,fresh,fresh),"Additional inventory appeared")
        try check(!stable(initial,reduced,reduced,13),"Lost offers")
        try check(stable(initial,initial,initial,12),"Static inventory fallback")
        try check(stable(initial,initial,initial,1,false) && stable(inboundScreen,inboundScreen,inboundScreen),"No extra wait for View or return")
        print("PASS delayed outbound inventory, same-size replacement, static inventory and immediate return")
        let late=changed(out,["id":"late","departure":"10:30","flights":["EY921","EY922"]])
        let expensive=changed(out,["id":"expensive","usd":530,"minutes":1180,"flights":["EY931","EY932"]])
        let options=try choices([expensive,late,back,slow,out])
        try check(options.map(\.id)==["a","late","slow","expensive"],"Order by price, then duration, then departure")
        try check(FareOffer.lowestTier(options).map(\.id)==["a","late","slow"],"Exclude faster but costlier flights")
        try check(FareOffer.lowestTier([options[3],options[0]])==[options[0]],"Singleton price tier")
        try check(FareOffer.lowestTier([]).isEmpty,"No phantom candidate")
        let first=options[0]
        try check(FareOffer.selection(" ey901 / EY902 ",in:options)==first,"Valid lowest selection")
        for reply in ["EY931 EY932","EY911 EY912","EY901","EY901 EY902 buy it",""]{
            try check(FareOffer.selection(reply,in:options)==nil,"Invalid model choice "+reply)
        }
        try rejects("stale day"){try choices([out],date:"10 Mar 2027")}
        try rejects("yearless date on initial card"){try choices([out],date:"09 Mar")}
        try rejects("unverified minimum"){try choices([out],min:525)}
        try rejects("absent minimum"){try screen("outbound",["offers":[out],"date":"09 Mar 2027"]).choices(query,out:true)}
        try rejects("duplicate ids"){try choices([out,out])}
        try rejects("wrong route"){try choices([back])}
        try rejects("wrong direction"){try screen("return",["offers":[out],"date":"09 Mar 2027","minUSD":529]).choices(query,out:true)}
        try rejects("oversized page"){try choices(Array(repeating:out,count:121))}
        for bad:Row in [["id":""],["departure":"25:00"],["arrival":"09:60"],["usd":0],["stops":0],["days":9],
                        ["minutes":0],["flights":["EY901","bad"]]]{
            try rejects("malformed offer \(bad)"){try choices([changed(out,bad)])}
        }
        let returning=try screen("return",["offers":[back],"date":"16 Mar 2027","minUSD":477.39]).choices(query,out:false)[0]
        print("PASS selected date, airport pair, lowest displayed fare, ties and model output")

        func leg(_ flight:String,_ from:String,_ to:String,_ dep:String,_ arr:String,_ date1:String,_ date2:String)->Row{
            ["flight":flight,"origin":from,"destination":to,"departure":dep,"arrival":arr,"departureDate":date1,"arrivalDate":date2]
        }
        let a=leg("EY901","JFK","AUH","08:30","05:50","09 Mar","10 Mar")
        let b=leg("EY902","AUH","BKK","07:10","16:40","10 Mar","10 Mar")
        let c=leg("EY903","BKK","AUH","19:30","22:50","16 Mar","16 Mar")
        let d=leg("EY904","AUH","JFK","00:45","07:50","17 Mar","17 Mar")
        func segment(_ legs:[Row],wait:Int=80,price:Double=529,cabin:Bool=true)throws->FareSegment{
            try FareSegment(first,query.start,screen("details",["legs":legs,"layoverMinutes":wait]),
                            screen("fare",["usd":price,"cabinOnly":cabin]))
        }
        let outbound=try segment([a,b])
        let inbound=try FareSegment(returning,query.end,screen("details",["legs":[c,d],"layoverMinutes":115]),
                                    screen("fare",["usd":477,"cabinOnly":true]))
        try check(outbound.layover==80 && inbound.layover==115,"Same-day or overnight transfer")
        try rejects("wrong transfer time"){try segment([a,b],wait:79)}
        try rejects("reversed transfer"){try segment([a,changed(b,["departure":"05:20"])])}
        try rejects("mismatched transfer airport"){try segment([a,changed(b,["origin":"DXB"])])}
        try rejects("changed flight"){try segment([changed(a,["flight":"EY991"]),b])}
        try rejects("stale arrival"){try segment([a,changed(b,["arrivalDate":"11 Mar"])])}
        try rejects("changed fare"){try segment([a,b],price:549)}
        print("PASS flight details, Basic price and overnight connection arithmetic")

        let row1=changed(out,["date":"09 Mar"]),row2=changed(back,["date":"16 Mar"])
        func quote(_ rows:[Row],total:Double=1006.08)throws->FareScreen{
            try screen("summary",["flights":rows,"usd":total])
        }
        let summary=try quote([row1,row2])
        let text=try FareSegment.receipt(query,outbound,inbound,summary)
        for item in ["USD 1006.08","EY901","EY902","EY903","EY904","1h 55m","No checked bag","Nothing was booked",query.address.absoluteString]{
            try check(text.contains(item),"Missing receipt item "+item)
        }
        try check(!FareSegment.receipt(query,segment([a,b],cabin:false),inbound,summary).contains("No checked bag"),"Unverified bag claim")
        try rejects("unrelated total"){try FareSegment.receipt(query,outbound,inbound,quote([row1,row2],total:999))}
        try rejects("changed departure"){try FareSegment.receipt(query,outbound,inbound,quote([row1,changed(row2,["departure":"19:31"])]))}
        try rejects("missing leg"){try FareSegment.receipt(query,outbound,inbound,quote([row1]))}
        try rejects("changed day offset"){try FareSegment.receipt(query,outbound,inbound,quote([changed(row1,["days":2]),row2]))}
        let staleYear=FareQuery(from:"JFK",to:"BKK",start:"2028-03-09",end:"2028-03-16")
        let staleRoute=FareQuery(from:"ORD",to:"BKK",start:query.start,end:query.end)
        try rejects("stale quote from another year"){try FareSegment.receipt(staleYear,outbound,inbound,summary)}
        try rejects("stale quote from another route"){try FareSegment.receipt(staleRoute,outbound,inbound,summary)}
        print("PASS receipt, round-trip total, evidence and stale itinerary checks")
    }
}
