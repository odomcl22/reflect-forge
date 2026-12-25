import Foundation

// Sparse local weights and a stub CPU client exercise the transport, never a
// trained model. The native C++ executable still validates real model headers.
@main struct BonsaiTests {
    struct Failure:Error {let message:String}
    static func require(_ ok:Bool,_ message:String) throws {
        guard ok else{throw Failure(message:message)}
    }
    static func main() async throws {
        let fm=FileManager.default
        let root=fm.temporaryDirectory.appendingPathComponent("ForgeBonsai-"+UUID().uuidString)
        defer{try? fm.removeItem(at:root)}
        for name in ["models","bin","reports"]{
            try fm.createDirectory(at:root.appendingPathComponent("v18/"+name),withIntermediateDirectories:true)
        }
        let filename="Bonsai-V18-Lattice.b18"
        let manifest:[String:Any]=["name":"Bonsai 2.5 V18 Lattice","file":filename,"bytes":5_450_437_280,
            "output_offset":11293344,"block_offsets":(1...64).map{$0*20000000}]
        let meta=root.appendingPathComponent("v18/reports/build.json")
        try JSONSerialization.data(withJSONObject:manifest).write(to:meta)
        let checkpoint=root.appendingPathComponent("v18/models/"+filename)
        let config=["kind":"bonsai","endpoint":root.path,"model":"V18 Lattice"]
        let script=root.appendingPathComponent("v18/bin/text")
        let fixture=#"""
        #!/usr/bin/python3 -IB
        import os,sys,time
        from pathlib import Path
        assert sys.argv[2]=='512'
        assert os.environ['BONSAI_STREAM']=='1'
        assert os.environ['V11_GPU']=='0'
        assert os.environ.get('V10_PLAIN')=='1'
        assert 'API_KEY' not in os.environ
        Path(sys.argv[1]).parent.joinpath('ran').touch()
        q=sys.stdin.buffer.read().decode()
        assert q.startswith('<|im_start|>system\nkeep<|im_end|>\n<|im_start|>user\n')
        _,raw=q.split('<|im_start|>user\n')
        goal,tail=raw.split('<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n')
        def cap(s):
            print(s)
            print('Reached the 512-token limit.',file=sys.stderr)
        if goal=='never': cap('hello')
        elif goal=='empty' or (goal=='exact' and tail=='end'):
            print('')
            print('The model ended the reply without producing text.',file=sys.stderr)
        elif goal=='exact': cap('end')
        elif goal=='partial': print('unconfirmed')
        elif goal=='slow': time.sleep(60)
        elif goal=='broken':
            print('client stopped',file=sys.stderr)
            sys.exit(3)
        elif not tail: cap('hello ☀\n')
        else:
            assert tail=='hello ☀\n',repr(tail)
            print('world')
            print('Finished 1 tokens in 1 s.',file=sys.stderr)
        """#
        try Data(fixture.utf8).write(to:script)
        try fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:script.path)
        try Data().write(to:checkpoint)
        try require(BonsaiInstallation.available(root.path).isEmpty,"short checkpoint")
        let h=try FileHandle(forWritingTo:checkpoint)
        try h.truncate(atOffset:5_450_437_280)
        try h.close()
        let models=Models()
        try require(try await models.list(config)==["V18 Lattice"],"discover")
        try require(!fm.fileExists(atPath:root.appendingPathComponent("v18/models/ran").path),"listing executed the model")
        func ask(_ goal:String) async throws -> String {
            var seen=""
            let result=try await models.chat(config,messages:[["role":"system","content":"keep"],["role":"user","content":goal]]){seen+=$0}
            try require(seen==result,"stream mismatch")
            return result
        }
        try require(try await ask("real")=="hello ☀\nworld","continuation changed bytes")
        try require(try await ask("exact")=="end","exact limit")
        let recovered=try await models.chat(config,messages:[["role":"system","content":"keep"],["role":"user","content":"real"]],resuming:(Data("hello ☀\n".utf8),4)){_ in}
        try require(recovered=="hello ☀\nworld","Recovery changed the original bytes.")
        for (goal,fragment) in [("empty","before completion"),("partial","before completion"),("never","4096"),("broken","client stopped"),("a<|im_start|>","delimiter"),(String(repeating:"x",count:65536),"too large")]{
            do{_=try await ask(goal);throw Failure(message:"Accepted bad response")}
            catch{try require(error.localizedDescription.contains(fragment),error.localizedDescription)}
        }
        let job=Task{try await ask("slow")}
        try await Task.sleep(for:.milliseconds(300))
        models.cancel()
        do{_=try await job.value;throw Failure(message:"cancel ignored")}catch is CancellationError{}
        print("PASS  Bonsai discovery, exact UTF-8 continuation, stop markers, cap, failure, role boundaries and cancellation")
    }
}
