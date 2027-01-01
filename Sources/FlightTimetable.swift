import Foundation

/// Read-only, date-specific airline calendars. Each leg has its own evidence.
/// An inferred connection is not a through ticket or a seat availability check.
@MainActor enum FlightTimetable {
    static let host="www.flightconnections.com"
    // This publisher selects dates in the visible calendar, not the URL.
    static func url(_ from:String,_ to:String,_ day:String)->URL {
        var target=URLComponents()
        target.scheme="https";target.host=host
        target.path="/flights-from-\(from.lowercased())-to-\(to.lowercased())"
        return target.url!
    }
    private static let zones=[
        "JFK":"America/New_York","BOS":"America/New_York","IAD":"America/New_York","ORD":"America/Chicago",
        "BKK":"Asia/Bangkok","AUH":"Asia/Dubai","LHR":"Europe/London","BOM":"Asia/Kolkata","DEL":"Asia/Kolkata",
        "YYZ":"America/Toronto","CDG":"Europe/Paris","FRA":"Europe/Berlin","SIN":"Asia/Singapore","SYD":"Australia/Sydney"
    ]
    private static func clock(_ code:String)throws->DateFormatter {
        guard let name=zones[code],let tz=TimeZone(identifier:name) else {
            throw FareError("No verified timetable time zone for this airport.")
        }
        let f=FareQuery.calendar("yyyy-MM-dd HH:mm")
        f.timeZone=tz
        return f
    }
    struct Leg {
        let from:String,to:String,flight:String,departure:String,arrival:String
        let start:Date,end:Date
        var day:String {String(departure.prefix(10))}
        var landing:String {String(arrival.prefix(10))}
        @MainActor var link:String {FlightTimetable.url(from,to,day).absoluteString}
    }
    // Clock times are local. Use the published route duration to disambiguate
    // the arrival day. Exclude inconsistent rows and repeated local DST hours.
    static func legs(_ page:[String:Any],from:String,to:String,day:String)throws->[Leg] {
        guard page["state"] as? String=="read",page["from"] as? String==from,
              page["to"] as? String==to,page["day"] as? String==day,
              let minutes=page["minutes"] as? Int,(30...1200).contains(minutes),
              let flights=page["flights"] as? [[String:String]],(1...32).contains(flights.count),
              Set(flights.compactMap{$0["flight"]}).count==flights.count else {
            throw FareError("The dated flight schedule was inconsistent.")
        }
        let origin=try clock(from),destination=try clock(to)
        func local(_ string:String,_ formatter:DateFormatter)->Date? {
            guard let t=formatter.date(from:string),formatter.string(from:t)==string,
                  formatter.string(from:t.addingTimeInterval(-3600)) != string,
                  formatter.string(from:t.addingTimeInterval(3600)) != string else {return nil}
            return t
        }
        return flights.compactMap{row in
            guard let number=row["flight"],number.range(of:#"^EY[0-9]{1,4}$"#,options:.regularExpression) != nil,
                  let dep=row["departure"],let arr=row["arrival"],
                  let start=local(day+" "+dep,origin) else {return nil}
            let estimated=start.addingTimeInterval(Double(minutes)*60)
            let candidates=(-1...1).compactMap{delta->Date? in
                let iso=String(destination.string(from:estimated.addingTimeInterval(Double(delta)*86400)).prefix(10))
                guard let end=local(iso+" "+arr,destination),end>start,abs(end.timeIntervalSince(estimated))<=3*3600 else{return nil}
                return end
            }
            guard candidates.count==1,let end=candidates.first else{return nil}
            return Leg(from:from,to:to,flight:number,departure:origin.string(from:start),
                       arrival:destination.string(from:end),start:start,end:end)
        }.sorted{$0.start<$1.start}
    }
    private static func readDay(_ browser:ChromeSession,_ source:String,_ from:String,_ to:String,_ day:String,close:Bool)async throws->[Leg] {
        var phase="choose",previous = -1,stalls=0,found=[Leg]()
        for _ in 0..<40 {
            try Task.checkCancellation()
            let command:[String:Any]=["from":from,"to":to,"day":day,"phase":phase,"previous":previous]
            let json=try JSONSerialization.data(withJSONObject:command)
            let expression="(\n"+source+"\n)("+String(decoding:json,as:UTF8.self)+")"
            guard let result=try await browser.evaluate(expression) as? [String:Any] else{break}
            switch result["state"] as? String {
            case "challenge":
                browser.close()
                throw FareError("FlightConnections requested verification. Timetable lookups stopped.")
            case "loading":
                stalls+=1
                if stalls>=14 {throw FareError("The flight calendar was not readable.")}
            case "next" where phase=="choose":
                guard let month=result["month"] as? Int,month>previous else {throw FareError("The timetable calendar stopped advancing.")}
                previous=month
            case "selected" where phase=="choose":phase="read"
            case "read" where phase=="read":
                found=try legs(result,from:from,to:to,day:day)
                if !close {return found}
                phase="close"
            case "closed" where phase=="close":return found
            case "empty" where phase=="choose":return []
            default:throw FareError("FlightConnections could not confirm the Etihad timetable.")
            }
            try await Task.sleep(for:.milliseconds(230))
        }
        throw FareError("The timetable could not be verified.")
    }
    private static func open(_ browser:ChromeSession,_ from:String,_ to:String,_ day:String)async throws{
        try await browser.navigate(url(from,to,day))
        guard browser.documentStatus==200 else{throw FareError("The timetable provider did not return a schedule.")}
    }
    private static func duration(_ elapsed:TimeInterval)->String {
        let minutes=Int(elapsed/60)
        return "\(minutes/60)h \(minutes%60)m"
    }
    static func report(_ first:[Leg],_ onward:[Leg],from:String,to:String,day:String)throws->[String:Any] {
        let direct=from=="AUH" || to=="AUH"
        let starts=first.filter{$0.from==from && $0.to==(direct ? to:"AUH") && $0.day==day}
        guard !starts.isEmpty else{throw FareError("No matching dated Etihad schedule was verified.")}
        var pairs=[[Leg]]()
        for leg in starts {
            if direct {pairs.append([leg]);continue}
            for next in onward where next.from==leg.to && next.to==to {
                let wait=next.start.timeIntervalSince(leg.end)
                if (90*60...18*3600).contains(wait){pairs.append([leg,next])}
            }
        }
        let complete = !pairs.isEmpty
        if !complete {pairs=starts.map{[$0]}}
        func elapsed(_ path:[Leg])->TimeInterval{path.last!.end.timeIntervalSince(path[0].start)}
        pairs.sort{
            if elapsed($0) != elapsed($1){return elapsed($0)<elapsed($1)}
            return $0[0].start<$1[0].start
        }
        var urls=[String](),numbers=[String](),lines=[String]()
        for path in pairs.prefix(2) {
            let rows=path.map{leg in
                if !urls.contains(leg.link){urls.append(leg.link)}
                if !numbers.contains(leg.flight){numbers.append(leg.flight)}
                return "**\(leg.flight)** \(leg.from) \(leg.departure) → \(leg.to) \(leg.arrival)"
            }
            let transfer=path.count==2 ? " · \(duration(path[1].start.timeIntervalSince(path[0].end))) in AUH":""
            lines.append("- "+rows.joined(separator:" · ")+" · "+duration(elapsed(path))+transfer)
        }
        if !complete {lines.append("Only the first leg was verified. I could not confirm an onward schedule to \(to).")}
        let sources=(complete ? pairs[0]:[starts[0]]).map{"[\($0.from) → \($0.to)](\($0.link))"}.joined(separator:" · ")
        lines.append("\nFlightConnections schedules · "+sources)
        return ["url":urls[0],"urls":urls,"text":lines.joined(separator:"\n"),"dated":true,
                "complete":complete,"flights":numbers]
    }
    static func read(_ browser:ChromeSession,query:FareQuery,out:Bool)async throws->[String:Any] {
        let from=out ? query.from:query.to,to=out ? query.to:query.from,day=out ? query.start:query.end
        let formatter=FareQuery.calendar("yyyy-MM-dd")
        guard from != to,zones[from] != nil,zones[to] != nil,
              let chosen=formatter.date(from:day),formatter.string(from:chosen)==day,
              let file=Bundle.main.url(forResource:"timetable",withExtension:"js") else {
            throw FareError("No dated timetable reader is available for that route.")
        }
        let source=try String(contentsOf:file,encoding:.utf8)
        let firstStop=from=="AUH" ? to:"AUH"
        try await open(browser,from,firstStop,day)
        let first=try await readDay(browser,source,from,firstStop,day,close:false)
        var next=[Leg]()
        if firstStop != to,let arrival=first.first?.landing,let date=formatter.date(from:arrival) {
            do {
                try await open(browser,firstStop,to,arrival)
                next=try await readDay(browser,source,firstStop,to,arrival,close:true)
                // A connection up to 18 hours later can cross midnight at
                // AUH only when the first flight lands at or after 06:00.
                let tomorrow=formatter.string(from:date.addingTimeInterval(86400))
                if first.contains(where:{$0.landing==tomorrow || String($0.arrival.suffix(5)) >= "06:00"}) {
                    next+=try await readDay(browser,source,firstStop,to,tomorrow,close:false)
                }
            }catch{
                if error is CancellationError || Task.isCancelled {throw CancellationError()}
                // Preserve only earlier validated evidence. Never retry a refusal.
            }
        }
        try Task.checkCancellation()
        return try report(first,next,from:from,to:to,day:day)
    }
}
