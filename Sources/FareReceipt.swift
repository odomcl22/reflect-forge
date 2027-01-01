import Foundation

struct FareScreen:Decodable {
    struct Leg:Decodable {
        let flight:String, origin:String, destination:String, departure:String, arrival:String, departureDate:String, arrivalDate:String
        var line:String {"**\(flight)** · \(origin) \(departureDate), \(departure) → \(destination) \(arrivalDate), \(arrival)"}
    }
    struct Summary:Decodable {
        let date:String, origin:String, destination:String, departure:String, arrival:String
        let days:Int, minutes:Int
        func matches(_ offer:FareOffer, _ day:String) -> Bool {
            FareQuery.matches(date,day,allowShort:true) && origin==offer.origin && destination==offer.destination &&
            departure==offer.departure && arrival==offer.arrival && days==offer.days && minutes==offer.minutes
        }
    }
    let state:String, reason:String?, cookies:Bool?
    let date:String?, offers:[FareOffer]?, minUSD:Double?, more:Bool?
    let legs:[Leg]?, layoverMinutes:Int?, accepted:Bool?, usd:Double?, cabinOnly:Bool?, flights:[Summary]?

    // A short first list can look complete even while the airline is still
    // merging connecting itineraries. Recheck the entire inventory, including
    // changes that leave the cheapest option and card count unchanged.
    func stableForSelection(after prior:FareScreen, original:FareScreen,
                            openingDetails:Bool, elapsed:Double)->Bool {
        guard state==prior.state,state==original.state,date==prior.date,
              offers==prior.offers,minUSD==prior.minUSD,more==prior.more,
              let offers, !offers.isEmpty, offers.count >= (original.offers?.count ?? 0)
        else {return false}
        if openingDetails && state=="outbound" && original.more==false && elapsed<12 {
            return more != original.more || offers != original.offers
        }
        return true
    }

    func choices(_ request:FareQuery,out:Bool)throws->[FareOffer]{
        guard state==(out ? "outbound":"return"),let date,FareQuery.matches(date,out ? request.start:request.end),
              let offers,offers.count<=120 else {throw FareError("The airline did not confirm the requested date.")}
        return try FareOffer.choices(offers,from:out ? request.from:request.to,to:out ? request.to:request.from,minimum:minUSD)
    }
}

struct FareSegment {
    let offer:FareOffer, day:String, details:[FareScreen.Leg], layover:Int
    let cabinOnly:Bool
    init(_ offer:FareOffer,_ day:String,_ info:FareScreen,_ fare:FareScreen)throws{
        guard info.state=="details",let legs=info.legs,let minutes=info.layoverMinutes,
              fare.state=="fare",let price=fare.usd,abs(price-offer.usd)<=0.51 else {
            throw FareError("Flight details or Basic pricing changed before selection.")
        }
        try self.init(offer,day,legs:legs,connection:minutes,cabinOnly:fare.cabinOnly==true)
    }
    init(_ offer:FareOffer,_ day:String,legs:[FareScreen.Leg],connection:Int,cabinOnly:Bool)throws{
        let iso=FareQuery.calendar("yyyy-MM-dd")
        guard let first=legs.first,let last=legs.last,
              offer.valid,legs.map(\.flight)==offer.flights,first.origin==offer.origin,last.destination==offer.destination,
              offer.departure==first.departure,offer.arrival==last.arrival,
              let start=iso.date(from:day),connection>=0,connection<offer.minutes else {
            throw FareError("Flight details or Basic pricing changed before selection.")
        }
        let dates=(0...offer.days).map{iso.string(from:start.addingTimeInterval(Double($0)*86400))}
        func local(_ date:String,_ time:String)throws->Int {
            guard let d=dates.firstIndex(where:{FareQuery.matches(date,$0,allowShort:true)}),
                  time.range(of:#"^(?:[01]\d|2[0-3]):[0-5]\d$"#,options:.regularExpression) != nil else {
                throw FareError("A flight time or date is inconsistent.")
            }
            return 1440*d+60*(Int(time.prefix(2)) ?? 0)+(Int(time.suffix(2)) ?? 0)
        }
        guard FareQuery.matches(first.departureDate,day,allowShort:true),
              FareQuery.matches(last.arrivalDate,dates[offer.days],allowShort:true) else {throw FareError("The journey dates changed.")}
        var total=0
        for (a,b) in zip(legs,legs.dropFirst()){
            let wait=try local(b.departureDate,b.departure)-local(a.arrivalDate,a.arrival)
            guard a.destination==b.origin,a.destination.range(of:#"^[A-Z]{3}$"#,options:.regularExpression) != nil,wait>0 else {throw FareError("The flight connection is inconsistent.")}
            total+=wait
        }
        guard total==connection else {throw FareError("The connection times do not add up.")}
        self.offer=offer;self.day=day;details=legs;layover=connection;self.cabinOnly=cabinOnly
    }
    var lines:String {
        var rows=details.map{"- "+$0.line}
        if layover>0 {rows.append("- \(details.dropLast().map(\.destination).joined(separator:", ")) · \(layover/60)h \(layover%60)m total connection time")}
        return rows.joined(separator:"\n")
    }
    static func receipt(_ query:FareQuery,_ out:Self,_ back:Self,_ page:FareScreen)throws->String{
        guard out.day==query.start,back.day==query.end,
              out.offer.origin==query.from,out.offer.destination==query.to,
              back.offer.origin==query.to,back.offer.destination==query.from,
              page.state=="summary",let rows=page.flights,rows.count==2,
              rows[0].matches(out.offer,query.start),rows[1].matches(back.offer,query.end),
              let usd=page.usd,usd>0,abs(usd-out.offer.usd-back.offer.usd)<=1.01 else {
            throw FareError("Etihad’s final price or itinerary does not match the selected flights. No verified total.")
        }
        let total=String(format:"%.2f",locale:Locale(identifier:"en_US_POSIX"),usd)
        let bags=(out.cabinOnly && back.cabinOnly) ? " No checked bag included." : ""
        return """
        **USD \(total) round trip** · Etihad Economy Basic for one adult, including taxes.\(bags)

        Lowest verified fare for \(query.from) ⇄ \(query.to) on the selected dates. All times are local.

        **Outbound · \(query.start) · \(out.offer.duration)**

        \(out.lines)

        **Return · \(query.end) · \(back.offer.duration)**

        \(back.lines)

        [Check the fare on Etihad](\(query.address.absoluteString)) · Prices can change. Nothing was booked.
        """
    }
}
