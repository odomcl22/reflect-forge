import Foundation

struct FareError: LocalizedError {
    let message:String
    init(_ message:String) {self.message=message}
    var errorDescription:String? {message}
}

// Flight search has a closed data contract. Neither a model nor page text can
// supply an address, JavaScript, an arbitrary selector or passenger data.
struct FareQuery:Equatable {
    let from:String, to:String, start:String, end:String
    static let airlinesHost="digital.etihad.com"
    static let usage="For Etihad, give two airport codes and both travel dates in YYYY-MM-DD format. One adult, round-trip economy, USD."
    static func calendar(_ format:String)->DateFormatter {
        let f=DateFormatter()
        f.locale=Locale(identifier:"en_US_POSIX")
        f.calendar=Calendar(identifier:.gregorian)
        f.timeZone=TimeZone(secondsFromGMT:0)
        f.dateFormat=format
        f.isLenient=false
        return f
    }
    static func dateLabel(_ iso:String,format:String="dd MMM yyyy")->String {
        guard let d=calendar("yyyy-MM-dd").date(from:iso) else {return ""}
        return calendar(format).string(from:d)
    }
    static func matches(_ value:String,_ iso:String,allowShort:Bool=false)->Bool{
        let s=value.lowercased().replacingOccurrences(of:",",with:"").split(whereSeparator:\.isWhitespace).joined(separator:" ")
        return (["dd MMM yyyy","d MMM yyyy","yyyy-MM-dd","dd MMM yy"]+(allowShort ? ["dd MMM","d MMM"] : [])).contains{dateLabel(iso,format:$0).lowercased()==s}
    }
    static func parse(_ input:String,now:Date=Date())throws->Self{
        guard input.utf8.count<=1200 else {throw FareError(usage)}
        let prompt=input.replacingOccurrences(of:"/fare",with:"",options:[.anchored,.caseInsensitive])
        let lower=prompt.lowercased()
        guard lower.contains("etihad") else {throw FareError(usage)}
        guard lower.range(of:#"\b(one[- ]?way|multi[- ]?city|business|first class|premium|children|child|infants?|kids?|seniors?|(?:two|three|four|five|six|seven|eight|nine|ten|[02-9]|[1-9][0-9]+)[ -]*(?:adults?|passengers?|guests?|people|tickets?|pax|travell?ers?)|cad|gbp|eur|aed|thb|jpy|aud|inr|cny|chf|hkd|sgd|nzd|php|mxn|krw|baht|rupees?|euros?|pounds?|yen)\b"#,options:.regularExpression)==nil else {
            throw FareError("This fare tool supports one adult in round-trip economy with prices in USD. No search was sent.")
        }
        func strings(_ pattern:String,_ subject:String)->[String] {
            guard let regex=try? NSRegularExpression(pattern:pattern) else{return []}
            return regex.matches(in:subject,range:NSRange(subject.startIndex...,in:subject)).compactMap{ match in
                Range(match.range,in:subject).map{String(subject[$0])}
            }
        }
        var codes=strings(#"\b[A-Z]{3}\b"#,prompt).filter{!["USD","USA","JAN","FEB","MAR","APR","MAY","JUN","JUL","AUG","SEP","OCT","NOV","DEC","AND","THE","FOR","ONE","NEW"].contains($0)}
        codes=codes.map{$0=="NYC" ? "JFK":$0}
        guard codes.count<=2 else {throw FareError(usage)}
        if codes.count != 2 {
            let names=["new york":"JFK","new york city":"JFK","nyc":"JFK","jfk":"JFK","bangkok":"BKK","bkk":"BKK","abu dhabi":"AUH","auh":"AUH","chicago":"ORD","boston":"BOS","london":"LHR","delhi":"DEL","mumbai":"BOM","washington":"IAD"]
            var found=[String]()
            for city in strings(#"\b(new york city|new york|nyc|jfk|bangkok|bkk|abu dhabi|auh|chicago|boston|london|delhi|mumbai|washington)\b"#,lower) {
                if let airport=names[city],found.last != airport {found.append(airport)}
            }
            guard codes.allSatisfy({found.contains($0) || $0=="NYC" && found.contains("JFK")}) else {throw FareError(usage)}
            codes=found
        }
        let terms=strings(#"(?i)\b(?:20\d\d-\d\d-\d\d|(?:Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:tember)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?) +\d{1,2}(?:,? +20\d\d)?)\b"#,prompt)
        guard codes.count==2,codes[0] != codes[1],terms.count==2 else {throw FareError(usage)}
        let fmt=calendar("yyyy-MM-dd")
        let dates=terms.compactMap{str->String? in
            if str.contains("-"){return fmt.date(from:str).map{fmt.string(from:$0)}==str ? str:nil}
            var s=str.replacingOccurrences(of:",",with:"")
            if s.split(separator:" ").count==2,let tail=terms.last?.suffix(4),Int(tail) != nil {s+=" "+tail}
            guard let date=calendar("MMM d yyyy").date(from:s) else{return nil}
            return fmt.string(from:date)
        }
        guard dates.count==2,dates[0]>=fmt.string(from:now),dates[0]<dates[1] else {throw FareError("Use two valid future dates in order, including the year. No search was sent.")}
        return Self(from:codes[0],to:codes[1],start:dates[0],end:dates[1])
    }
    var address:URL {
        var link=URLComponents()
        link.scheme="https";link.host=Self.airlinesHost;link.path="/book/search"
        let data=[("B_LOCATION",from),("E_LOCATION",to),("DATE_1",start.replacingOccurrences(of:"-",with:"")+"0000"),
                  ("TRAVELERS","ADT"),("LANGUAGE","EN"),("CABIN","E"),("CHANNEL","DESKTOP"),
                  ("TRIP_FLOW_TYPE","AVAILABILITY"),("TRIP_TYPE","R"),("DATE_2",end.replacingOccurrences(of:"-",with:"")+"0000")]
        link.queryItems=data.map{URLQueryItem(name:$0.0,value:$0.1)}
        return link.url!
    }
    var comparison:URL {
        var link=URLComponents()
        link.scheme="https";link.host="www.google.com";link.path="/travel/flights"
        // Ask for the route and dates. Filter Etihad locally after seeing
        // all carriers. Some sites misread a carrier suffix as a location.
        let phrase="Flights from \(from) to \(to) on \(start) through \(end)"
        link.queryItems=[("q",phrase),("hl","en"),("gl","US"),("curr","USD")].map{URLQueryItem(name:$0.0,value:$0.1)}
        return link.url!
    }
    var description:String {"Etihad · \(from) ⇄ \(to) · \(start) – \(end) · 1 adult · Economy · USD"}
}

struct FareOffer:Decodable,Equatable {
    let id:String, flights:[String], origin:String, destination:String, departure:String, arrival:String
    let days:Int, minutes:Int, stops:Int
    let usd:Double
    var valid:Bool {validCard && flights.count==stops+1}
    var validCard:Bool {
        !id.isEmpty && id.utf8.count<=240 && usd.isFinite && (1...99999).contains(usd) &&
        (0...3).contains(days) && (1...4320).contains(minutes) && (0...3).contains(stops) &&
        (flights.isEmpty || flights.count==stops+1) && flights.allSatisfy{$0.range(of:#"^[A-Z0-9]{2}[0-9]{1,4}$"#,options:.regularExpression) != nil} &&
        [departure,arrival].allSatisfy{$0.range(of:#"^(?:[01]\d|2[0-3]):[0-5]\d$"#,options:.regularExpression) != nil}
    }
    static func ordered(_ a:Self,_ b:Self)->Bool {
        if a.usd != b.usd {return a.usd < b.usd}
        if a.minutes != b.minutes {return a.minutes < b.minutes}
        return a.departure < b.departure
    }
    var tag:String {flights.joined(separator:" ")}
    var duration:String {"\(minutes/60)h \(minutes%60)m"}
    static func choices(_ items:[Self], from:String,to:String,minimum:Double?) throws->[Self] {
        let options=items.filter{$0.valid && $0.origin==from && $0.destination==to && $0.flights.allSatisfy{$0.hasPrefix("EY")}}.sorted(by:ordered)
        guard let first=options.first, Set(options.map(\.id)).count==options.count else {throw FareError("No unique flights were verified for the requested airports.")}
        guard let minimum,minimum>0,abs(first.usd-minimum)<=0.51 else {throw FareError("The lowest flight price did not agree with the selected day’s fare.")}
        return options
    }
    // The approved objective makes price a hard constraint. A shorter
    // but costlier itinerary must never compete in the tie-break.
    static func lowestTier(_ options:[Self])->[Self] {
        guard let lowest=options.map(\.usd).min() else{return []}
        return Array(options.filter{$0.usd==lowest}.sorted(by:ordered).prefix(5))
    }
    static func selection(_ response:String,in options:[Self])->Self? {
        let raw=response.trimmingCharacters(in:.whitespacesAndNewlines).uppercased()
        guard let first=options.first,raw.utf8.count<=90 else{return nil}
        let compact=raw.replacingOccurrences(of:#"[\s,/+\-]"#,with:"",options:.regularExpression)
        return compact==first.flights.joined() ? first:nil
    }
}
