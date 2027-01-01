import Foundation

/// A public site's complete, visible itinerary. The caller owns the source
/// approval and must discard truncated observations. No generated text, page
/// links or arbitrary markup are ever copied into the verified receipt.
@MainActor enum VisibleFare {
    private static let zones=["JFK":"America/New_York","AUH":"Asia/Dubai","BKK":"Asia/Bangkok"]
    private struct Event {
        let airport:String, day:String, time:String, date:Date
        var label:String {"\(airport) \(day) \(time)"}
    }
    private struct Leg {
        let flight:String, depart:Event, arrive:Event
        var fields:[String:String] {
            ["flight":flight,"origin":depart.airport,"destination":arrive.airport,
             "departureDate":depart.day,"arrivalDate":arrive.day,"departure":depart.time,"arrival":arrive.time]
        }
        var line:String {"- **\(flight)** \(depart.label) → \(arrive.label)"}
    }
    private struct Quote {
        let cents:Int, legs:[Leg], waits:[Int], minutes:Int
    }

    /// Blank lines and standalone dividers bound offers. Never borrow a
    /// price, ticket disclosure or missing leg from a neighboring card.
    static func inspect(_ text:String,query q:FareQuery)->[String:Any]? {
        guard text.utf8.count<=64_000,Set([q.from,q.to])==Set(["JFK","BKK"]),q.start<q.end else{return nil}
        let body=text.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n")
            .replacingOccurrences(of:#"(?m)^[ \t]*[-=─—]{3,}[ \t]*$"#,with:"",options:.regularExpression)
            .replacingOccurrences(of:#"\n[ \t]*\n+"#,with:"\n\n",options:.regularExpression)
        let cards=body.components(separatedBy:"\n\n").filter{!$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}
        guard (1...24).contains(cards.count) else{return nil}
        var offers=[Quote](),seen=Set<String>()
        for card in cards {
            guard let offer=parse(card,q),seen.insert(offer.legs.map(\.flight).joined(separator:" ")).inserted else{return nil}
            offers.append(offer)
        }
        guard let choice=offers.min(by:{($0.cents,$0.minutes)<($1.cents,$1.minutes)}) else{return nil}
        let amount=Double(choice.cents)/100
        let usd=String(format:"%.2f",locale:Locale(identifier:"en_US_POSIX"),amount)
        let legs=choice.legs
        func wait(_ i:Int)->String {"\(choice.waits[i]/60)h \(choice.waits[i]%60)m in AUH"}
        let message="""
        **USD \(usd) round trip** · Etihad Economy for one adult, including taxes.

        Lowest of \(offers.count) complete public ticket listing\(offers.count==1 ? "":"s") checked on this page. All times are local.

        **Outbound · \(q.start) · \(wait(0))**

        \(legs[0].line)
        \(legs[1].line)

        **Return · \(q.end) · \(wait(1))**

        \(legs[2].line)
        \(legs[3].line)

        Price and availability can change. Nothing was booked.
        """
        return ["verified":true,"usd":amount,"flights":legs.map(\.flight),"legs":legs.map(\.fields),
                "layovers":choice.waits,"optionCount":offers.count,"text":message]
    }

    // Work only with known fields and labels. Unconsumed numbers, carrier
    // names, mixed cabins, estimates and stale/conditional prices fail closed.
    private static func parse(_ card:String,_ q:FareQuery)->Quote? {
        guard card.utf8.count<=4600 else{return nil}
        var s=card.uppercased().replacingOccurrences(of:#"[\s\u200b\u200e\u200f]+"#,with:" ",options:.regularExpression)
            .replacingOccurrences(of:"‑",with:"-")
        func take(_ pattern:String)->[String] {
            let regex=try! NSRegularExpression(pattern:pattern)
            let range=NSRange(s.startIndex...,in:s)
            let parts=regex.matches(in:s,range:range).compactMap{match in Range(match.range,in:s).map{String(s[$0])}}
            s=regex.stringByReplacingMatches(in:s,range:range,withTemplate:" ")
            return parts
        }
        guard !take(#"\bETIHAD(?: AIRWAYS)?\b"#).isEmpty,
              !take(#"\bECONOMY\b"#).isEmpty,
              take(#"\b(?:1|ONE) ADULT\b"#).count==1,
              take(#"\b(?:ROUND[ -]?TRIP|RETURN) (?:FLIGHT )?TICKET\b|\b(?:THROUGH|SINGLE|ONE|1)[ -]TICKET\b"#).count==1 else{return nil}
        // A single ticket alone cannot establish the round-trip product.
        let original=card.uppercased().replacingOccurrences(of:#"\s+"#,with:" ",options:.regularExpression)
        guard original.range(of:#"\b(?:ROUND[ ‑-]?TRIP|RETURN TICKET)\b"#,options:.regularExpression) != nil,
              take(#"\b(?:INCL(?:UDES|UDING)?\.? (?:ALL )?TAX(?:ES)?(?: (?:AND|&) FEES)?|(?:ALL )?TAX(?:ES)?(?: (?:AND|&) FEES)? INCLUDED)\b"#).count==1 else{return nil}
        _=take(#"\bROUND[ -]?TRIP\b"#)
        let amount=#"(?:[1-9][0-9]?,[0-9]{3}|[1-9][0-9]{0,4})(?:\.[0-9]{2})?"#
        let cash="(?:(?:USD *\\$?|US\\$) *"+amount+"|\\$?"+amount+" *USD)"
        let total=#"(?:GRAND )?TOTAL(?: (?:PRICE|FARE|COST|AMOUNT|FOR BOTH FLIGHTS))?"#
        let sep=#"[ :·()|,]*"#
        let prices=take("(?<![A-Z0-9.,])(?:"+total+sep+cash+"|"+cash+sep+total+")(?![A-Z0-9.,])")
        guard prices.count==1,let pennies=prices[0].firstMatch(of:#/[0-9][0-9,]*(?:\.[0-9]{2})?/#),
              let value=Double(pennies.0.replacingOccurrences(of:",",with:"")),value>0,value<100000 else{return nil}
        let waits=take(#"\b(?:LAYOVER|CONNECTION|TRANSFER)(?: AT AUH| IN AUH)?[ :·]*[0-9]{1,2} *(?:HOURS?|HRS?|H)(?: *[0-5]?[0-9] *(?:MINUTES?|MINS?|M))?\b|\b[0-9]{1,2} *(?:HOURS?|HRS?|H)(?: *[0-5]?[0-9] *(?:MINUTES?|MINS?|M))? (?:LAYOVER|CONNECTION|TRANSFER)(?: AT AUH| IN AUH)?\b"#)
        let stated=waits.map{item->Int in
            let parts=item.matches(of:#/[0-9]+/#).compactMap{Int($0.0)}
            return (parts.first ?? 0)*60+(parts.dropFirst().first ?? 0)
        }
        let day=#"(?:20[0-9]{2}-[0-9]{2}-[0-9]{2}|(?:[A-Z]{3,9} [0-9]{1,2}|[0-9]{1,2} [A-Z]{3,9}),? 20[0-9]{2})"#
        let weekday=#"(?:(?:MON(?:DAY)?|TUE(?:SDAY)?|WED(?:NESDAY)?|THU(?:RSDAY)?|FRI(?:DAY)?|SAT(?:URDAY)?|SUN(?:DAY)?),? )?"#
        let fields=take(#"\b(?:EY[ -]?[0-9]{1,4}|JFK|AUH|BKK|[0-9]{1,2}:[0-5][0-9](?: ?[AP]M)?|"#+weekday+day+#")\b"#)
        guard fields.count==28 else{return nil}
        let labels=Set("TRIP TICKET SUMMARY YOUR FLIGHT FLIGHTS DETAILS ITINERARY BOOKING REVIEW SELECTED OPERATED BY FARE BASIC STANDARD VALUE COMFORT DELUXE OUTBOUND INBOUND RETURN DEPARTING RETURNING DEPART DEPARTS DEPARTURE ARRIVE ARRIVES ARRIVAL DATE TIME TIMES ALL LOCAL FROM TO NEW YORK ABU DHABI BANGKOK INTERNATIONAL AIRPORT ZAYED SUVARNABHUMI JOHN F KENNEDY NUMBER VIA AT ON".split(separator:" "))
        guard !s.contains("FROM USD"),s.range(of:#"[^A-Z :·•|,().→–—-]"#,options:.regularExpression)==nil,
              s.split(whereSeparator:{!$0.isLetter}).allSatisfy(labels.contains) else{return nil}
        let expected=[q.from,"AUH","AUH",q.to,q.to,"AUH","AUH",q.from]
        var legs=[Leg](),ids=Set<String>()
        for i in 0..<4 {
            var tokens=Array(fields[(7*i)..<(7*i+7)])
            guard let n=tokens.firstIndex(where:{$0.hasPrefix("EY")}),[0,3,6].contains(n),
                  let id=Int(tokens.remove(at:n).filter(\.isNumber)),id>0 else{return nil}
            let flight="EY\(id)"
            guard ids.insert(flight).inserted,
                  let depart=event(Array(tokens.prefix(3)),airport:expected[2*i]),
                  let arrive=event(Array(tokens.suffix(3)),airport:expected[2*i+1]) else{return nil}
            let elapsed=arrive.date.timeIntervalSince(depart.date)/60
            guard (60...1320).contains(elapsed) else{return nil}
            legs.append(Leg(flight:flight,depart:depart,arrive:arrive))
        }
        func gap(_ a:Int,_ b:Int)->Int {Int(legs[b].depart.date.timeIntervalSince(legs[a].arrive.date)/60)}
        let connections=[gap(0,1),gap(2,3)]
        guard legs[0].depart.day==q.start,legs[2].depart.day==q.end,gap(1,2)>0,
              connections.allSatisfy({(90...1080).contains($0)}),stated.isEmpty || stated==connections else{return nil}
        let elapsed=legs[1].arrive.date.timeIntervalSince(legs[0].depart.date)+legs[3].arrive.date.timeIntervalSince(legs[2].depart.date)
        return Quote(cents:Int((value*100).rounded()),legs:legs,waits:connections,minutes:Int(elapsed/60))
    }

    private static func event(_ words:[String],airport:String)->Event? {
        guard words.contains(airport),let zone=zones[airport].flatMap(TimeZone.init(identifier:)),
              let clock=words.first(where:{$0.contains(":")}),let stamp=words.first(where:{$0.count>=10 && !$0.contains(":")}) else{return nil}
        let date=stamp.replacingOccurrences(of:",",with:"").split(separator:" ").map(String.init)
        guard let last=date.last else{return nil}
        let iso:String
        if last.contains("-"){iso=last}
        else{
            guard date.count>=3,let a=date.dropLast().last,let b=date.dropLast(2).last,
                  let d=Int(a) ?? Int(b) else{return nil}
            let month=Int(a)==nil ? a:b
            guard let m=FareQuery.calendar("MMMM").monthSymbols.firstIndex(where:{$0.uppercased()==month || $0.uppercased().prefix(3)==month}) else{return nil}
            iso=String(format:"%@-%02d-%02d",last,m+1,d)
        }
        let fields=clock.replacingOccurrences(of:" ",with:"").split(separator:":")
        guard let h=Int(fields[0]),let min=Int(fields[1].prefix(2)) else{return nil}
        let am=clock.hasSuffix("AM"),pm=clock.hasSuffix("PM")
        guard am || pm ? (1...12).contains(h):h<24 else{return nil}
        let normal=String(format:"%02d:%02d",am || pm ? h%12+(pm ? 12:0):h,min)
        let fmt=FareQuery.calendar("yyyy-MM-dd HH:mm")
        fmt.timeZone=zone
        let exact=iso+" "+normal
        guard let instant=fmt.date(from:exact),fmt.string(from:instant)==exact,
              fmt.string(from:instant.addingTimeInterval(3600)) != exact,
              fmt.string(from:instant.addingTimeInterval(-3600)) != exact else{return nil}
        if date.count>(last.contains("-") ? 1:3) {
            fmt.dateFormat="EEEE"
            let weekday=fmt.string(from:instant).uppercased()
            guard date[0]==weekday || date[0]==String(weekday.prefix(3)) else{return nil}
        }
        return Event(airport:airport,day:iso,time:normal,date:instant)
    }
}
