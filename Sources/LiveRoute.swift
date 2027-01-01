import Foundation

struct LiveFailure: LocalizedError {
    let errorDescription: String?
    init(_ message:String) {errorDescription=message}
}

/// A branch is a finite list of reviewed status/button pairs. Only the
/// status is read from the screen. It can never supply a new action.
struct LiveRecovery {
    let success:String
    let failures:[String]
    let buttons:[String]
    var states:[String] {[success]+failures}
    init(_ text:String,slot:String) throws {
        let parts=text.components(separatedBy:"|").map{$0.trimmingCharacters(in:.whitespaces)}
        let invalid=LiveFailure("Use recover Ready | Outage => Backup with one to three distinct alternatives.")
        guard (2...4).contains(parts.count) else {throw invalid}
        var faults=[String](),options=[String]()
        for clause in parts.dropFirst(){
            let row=clause.components(separatedBy:"=>").map{$0.trimmingCharacters(in:.whitespaces)}
            guard row.count==2 else {throw invalid}
            faults.append(row[0]);options.append(row[1])
        }
        let names=[parts[0]]+faults+options
        guard Set(names.map(LiveVision.normalized)).count==names.count else {throw invalid}
        for label in names {
            guard label.range(of:#"^[\p{L}\p{N}][\p{L}\p{N}\p{M} '.()\-]{0,59}$"#,options:.regularExpression) != nil,
                  !DesktopPolicy.sensitive(label) else {throw invalid}
        }
        for button in options {
            guard button.range(of:#"(?i)\b(remove|erase|approve|confirm|unlock|grant|subscribe|checkout)\b"#,options:.regularExpression)==nil else {throw invalid}
            _=try LiveRoute(slot+" press "+button+"\n"+slot+" see Checked",selected:[slot])
        }
        success=parts[0];failures=faults;buttons=options
    }
    func match(_ lines:[String]) throws -> Int? {
        let lookup=states.map(LiveVision.normalized)
        let matches=lines.compactMap{lookup.firstIndex(of:LiveVision.normalized($0))}
        guard matches.count<=1 else {throw LiveFailure("Conflicting status lines. No fallback was attempted.")}
        return matches.first
    }
    var description:String {
        let rules=zip(failures,buttons).map{"“"+$0.0+"” → press “"+$0.1+"”"}
        return "Verify “"+success+"”. One fallback if needed · "+rules.joined(separator:" or ")
    }
}

struct LiveStep {
    let slot:String
    let op:String
    let label:String
    let value:String
    var recovery:LiveRecovery?=nil
    var checkpoint:Bool {op=="see" || op=="read" || recovery != nil}
    var description:String {
        if let recovery {return recovery.description}
        switch op {
        case "type":return "Type “"+value+"” into “"+label+"”"
        case "see":return "Wait for “"+value+"”"
        case "read":return "Read one word after “"+label+"” as $value"
        case "scrollUp","scrollDown":return (op=="scrollUp" ? "Scroll up":"Scroll down")+(label.isEmpty ? "":" in "+label)
        default:return op.capitalized+" “"+label+"”"
        }
    }
    func resolve(_ word:String?) throws -> String {
        if !value.contains("$value") {return value}
        guard let word else {throw LiveFailure("No verified word to use.")}
        return value.replacingOccurrences(of:"$value",with:word)
    }
    func command(_ word:String?) throws -> [String:Any] {
        guard recovery==nil else {throw LiveFailure("Recovery requires verified observations.")}
        var data:[String:Any]=["op":op]
        if !label.isEmpty {data["label"]=label}
        if op=="type" {data["text"]=try resolve(word)}
        return data
    }
}

struct LiveRoute {
    let steps:[LiveStep]
    let slots:Set<String>
    static let maximum=25
    init(_ plan:String,selected:Set<String>) throws {
        guard !selected.isEmpty,selected.isSubset(of:["A","B","W"]),plan.utf8.count<=4096 else {
            throw LiveFailure("Select targets and keep the routine under 4 KB.")
        }
        var lines=plan.replacingOccurrences(of:"\r\n",with:"\n").split(separator:"\n").map{String($0).trimmingCharacters(in:.whitespaces)}.filter{!$0.isEmpty}
        if lines.count>2,["```","```text","```plain"].contains(lines.first!),lines.last=="```" {lines.removeFirst(); lines.removeLast()}
        guard (1...Self.maximum).contains(lines.count) else {throw LiveFailure("Use 1–25 complete lines, one action per line.")}
        var parsed=[LiveStep](),used=Set<String>(),hasValue=false
        for (i,line) in lines.enumerated(){
            let invalid=LiveFailure("Line \(i+1) needs a selected target, supported operation and exact visible label.")
            guard line.utf8.count<=350, PreviewPixels.clean(line,maxScalars:350)==line else {throw invalid}
            let fields=line.split(separator:" ",maxSplits:2,omittingEmptySubsequences:true).map(String.init)
            guard fields.count>=2, selected.contains(fields[0]) else {throw invalid}
            let slot=fields[0], op=fields[1]
            if let previous=parsed.last,previous.slot != slot,!previous.checkpoint {
                throw LiveFailure("Add a see or read check before leaving "+previous.slot+".")
            }
            let argument=fields.count==3 ? fields[2].trimmingCharacters(in:.whitespaces):""
            var label=argument, value=""
            var recovery:LiveRecovery?
            switch op {
            case "recover":
                guard let prior=parsed.last,prior.slot==slot,prior.op=="press" else {
                    throw LiveFailure("Place recover immediately after the press it verifies on the same target.")
                }
                recovery=try LiveRecovery(argument,slot:slot)
                label=""
            case "type":
                guard let sep=argument.firstIndex(of:":") else {throw invalid}
                label=String(argument[..<sep]).trimmingCharacters(in:.whitespaces)
                value=String(argument[argument.index(after:sep)...]).trimmingCharacters(in:.whitespaces)
                guard !label.isEmpty,!value.isEmpty,value.utf8.count<=200 else {throw invalid}
                if value.contains("$value") && (slot=="W" || value != "$value") {
                    throw LiveFailure("A captured word can go only into a reviewed Mac field as $value.")
                }
            case "focus","press":guard !label.isEmpty else {throw invalid}
            case "see":
                value=argument;label=""
                guard !value.isEmpty,value.count<=110 else {throw invalid}
            case "read":
                guard !hasValue,label.range(of:"^[A-Za-z]{2,24}$",options:.regularExpression) != nil else {
                    throw LiveFailure("Use read once with one plain-word label.")
                }
                hasValue=true
            case "scrollUp","scrollDown":guard (slot=="W")==label.isEmpty else {throw invalid}
            default:throw invalid
            }
            guard !label.contains("$"), label.count<=120, !value.contains("$value") || hasValue else {throw invalid}
            if !label.isEmpty && (DesktopPolicy.sensitive(label) || label.range(of:#"(?i)\b(send|submit|delete|transfer|purchase|buy|authorize|install|allow|pay|publish|post|share|sign in|log in|password|token|secret|payment|card|security|authentication|otp|passcode|verification)\b"#,options:.regularExpression) != nil) {
                throw LiveFailure("This control needs manual review outside a live run.")
            }
            if op=="press" || recovery != nil {
                let earlier=parsed.filter{$0.slot==slot}
                let previous=earlier.flatMap{$0.recovery?.buttons ?? []}.map(LiveVision.normalized)
                if op=="press",previous.contains(LiveVision.normalized(label)) {throw invalid}
                if let recovery {
                    let usedLabels=Set(previous+earlier.filter{$0.op=="press"}.map{LiveVision.normalized($0.label)})
                    guard usedLabels.isDisjoint(with:recovery.buttons.map(LiveVision.normalized)) else {
                        throw LiveFailure("A fallback must be different from every other press on that target.")
                    }
                }
            }
            used.insert(slot)
            parsed.append(LiveStep(slot:slot,op:op,label:label,value:value,recovery:recovery))
        }
        guard used==selected else {throw LiveFailure("The plan must include every selected target. Deselect unused targets.")}
        guard parsed.last?.checkpoint==true else {throw LiveFailure("End with a see or read check so Forge can verify the outcome.")}
        steps=parsed;slots=used
    }
}

// Compare whole OCR tokens, without allowing e.g. a failed result of 120
// to satisfy an expectation of 12. Never feed recognized instructions back
// into the parser. A captured variable is a single short alphabetic word.
enum LiveVision {
    static func normalized(_ string:String)->String {
        string.uppercased().split(whereSeparator:{$0.isWhitespace}).joined(separator:" ")
    }
    static func match(_ expected:String,in lines:[String])->Bool {
        let target=normalized(expected)
        return !target.isEmpty && lines.contains{normalized($0)==target}
    }
    static func word(after label:String,in lines:[String])->String? {
        let prefix=normalized(label)+" "
        let values=lines.map(normalized).filter{$0.hasPrefix(prefix)}
        guard values.count==1 else {return nil}
        let value=String(values[0].dropFirst(prefix.count))
        guard value.range(of:"^[A-Z]{3,20}$",options:.regularExpression) != nil else {return nil}
        return value
    }
}
