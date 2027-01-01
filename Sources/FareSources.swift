import Foundation

@MainActor enum FareSources {
    static var review:String {
        "If Etihad fails, search \(ReflectBrowser.providerName) for these airports, dates and Etihad. The model can choose Google Flights, Booking.com, FlightConnections schedules and up to two public search results. The Etihad page has a read-only live preview. Forge can acknowledge Basic fare restrictions to see the price. It cannot buy an upgrade. In isolated Chrome, Forge may follow matching links, expand details, scroll, filter and submit only the reviewed trip or public search text on each site. Up to six controls per general visit and one visible reload per failed Google search stage, outbound and return. The model sees public labels. No sign-in or booking."
    }
    static func search(_ q:FareQuery)->String {
        "Etihad flights \(q.from) \(q.to) \(q.start) \(q.end) round trip fares USD"
    }

    // Keep the page reader independent of how a URL was obtained. This
    // deliberately rejects date grids, teasers and separately priced legs.
    static func publishedPrice(_ body:String,for q:FareQuery)->Double?{
        let fields=body.split(whereSeparator:\.isNewline).filter{$0.utf8.count<=600}
        var prices=[Double]()
        for field in fields {
            let s=field.lowercased()
            guard s.contains("etihad"),s.contains(q.from.lowercased()),s.contains(q.to.lowercased()),
                  s.contains("economy"),!s.contains("premium"),s.firstMatch(of:#/\b1 adult\b/#) != nil,s.contains("round trip") || s.contains("round-trip"),
                  s.firstMatch(of:#/\btotal\b/#) != nil,s.firstMatch(of:#/\b(incl(?:uding|udes|uded)?\.? (?:all )?tax(?:es)?|tax(?:es)? incl(?:uded)?\.?)\b/#) != nil,s.contains("usd"),
                  s.range(of:#"\b(starting|from usd|per leg|excluded|excludes|before tax|one.way|each way|sample|example|expired|sold out|unavailable|last seen|additional tax|indicative|not included|plus tax)\b"#,options:.regularExpression)==nil,
                  let a=s.range(of:q.from.lowercased()),let b=s.range(of:q.to.lowercased()),a.upperBound<=b.lowerBound else {continue}
            let dates=s.matches(of:#/\b20\d\d-\d\d-\d\d\b/#).map{String($0.output)}
            guard dates==[q.start,q.end] else {continue}
            let numbers=s.matches(of:#/\busd\s*\$?([\d,]+(?:\.\d{1,2})?)(?![\d.])/#)
            guard numbers.count==1,let number=numbers.first,let v=Double(number.1.replacingOccurrences(of:",",with:"")),
                  v>=1 && v<=99999 else {continue}
            prices.append(v)
        }
        return prices.min()
    }

    static func booking(_ q:FareQuery)->URL{
        var target=URLComponents()
        target.scheme="https";target.host="flights.booking.com"
        target.path="/flights/\(q.from).AIRPORT-\(q.to).AIRPORT/"
        let params=[("type","ROUNDTRIP"),("adults","1"),("cabinClass","ECONOMY"),("children",""),
                    ("from",q.from+".AIRPORT"),("to",q.to+".AIRPORT"),("depart",q.start),("return",q.end),
                    ("sort","CHEAPEST"),("selected_currency","USD"),("lang","en-us")]
        target.queryItems=params.map{URLQueryItem(name:$0.0,value:$0.1)}
        return target.url!
    }

    static func relevant(_ q:FareQuery,found:[SourceChoice])->[SourceChoice] {
        found.filter { item in
            guard !item.key.hasSuffix(".wikipedia.org"),item.key != "wikipedia.org" else{return false}
            let path=(item.host+" "+item.url.path).lowercased()
            let terms=Set(PublicResearch.words(path))
            return ["flight","airfare","airline","etihad","airways","skyscanner","travel","booking"].contains(where:path.contains)
                || (terms.contains(q.from.lowercased()) && terms.contains(q.to.lowercased()))
        }
    }
    static func seed(_ q:FareQuery,found:[SourceChoice])->SourcePool{
        var pool=SourcePool(limit:5)
        pool.add(SourceChoice(url:q.comparison,label:"Google Flights · exact-date round-trip prices"))
        pool.add(SourceChoice(url:booking(q),label:"Booking.com · exact-date round-trip listings"))
        for item in relevant(q,found:found).prefix(2){pool.add(item)}
        pool.add(SourceChoice(url:FlightTimetable.url(q.from,q.to,q.start),label:"FlightConnections · schedules only"))
        return pool
    }
}
