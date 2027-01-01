"""Build the optional instrumented Bonsai clients without writing to the model kit."""
import hashlib
from pathlib import Path
import subprocess
import sys
import tempfile

# Instrument only the reviewed Compass and Contour clients. A different revision can
# move work between phases even if the markers below still happen to match.
CLIENTS = {
    "v21":"a59a69be6ecafa11aa086de0104581cd1d0428dd07069a01e63493e5691412a0",
    "v22":"eb75b3fba3c5a028dfbe67a0dab9e7d09caae8c9b98d1816420727d8224d6d81",
}


def instrument(source):
    def before(marker, code):
        nonlocal source
        if source.count(marker) != 1:
            raise ValueError("Bonsai timing marker changed: " + marker)
        source = source.replace(marker, code + "\n" + marker)

    # The client interleaves tokenization and decoder allocation. Attribute
    # those intervals separately. The weights are memory mapped, so page
    # faults during evaluation naturally count toward the phase using them.
    before("    llama_backend_init();", """    using ForgeClock=std::chrono::steady_clock;
    const auto setupStart=ForgeClock::now();""")
    before("    Tokens history(s.size()+16);", "    const auto tokenizeStart=ForgeClock::now();")
    before('    ui.preparing("Preparing decoder");', """    const auto decoderStart=ForgeClock::now();
    const int inputTokens=n;""")
    before("    Token next=-1;", "    const auto prefillStart=ForgeClock::now();")
    before("    if(allowance){", "    const auto generateStart=ForgeClock::now();")
    before("    const int status=ui.finish", "    const auto generateEnd=ForgeClock::now();")
    before("    llama_batch_free(b);", r"""    const auto *timing=std::getenv("FORGE_TIMING");
    if(status==0 && timing && !std::strcmp(timing,"1")){
        auto micros=[](ForgeClock::duration d)->long long {
            return std::chrono::duration_cast<std::chrono::microseconds>(d).count();
        };
        std::fprintf(stderr,"FORGE_TIMING %lld %lld %lld %d %d\n",
            micros((tokenizeStart-setupStart)+(prefillStart-decoderStart)),
            micros((decoderStart-tokenizeStart)+(generateStart-prefillStart)),
            micros(generateEnd-generateStart),inputTokens,produced);
    }""")
    return "#include <chrono>\n" + source


def build(root, target, version="v21"):
    digest = CLIENTS[version]
    source = root / version / "client/text.cpp"
    includes = [version + "/client", "v17/src", "v13/runner", "runtime/src/include", "runtime/src/ggml/include"]
    if not source.is_file() or not all((root / d).is_dir() for d in includes):
        print(f"{version.upper()} source dependencies unavailable. Keeping the prebuilt client.", file=sys.stderr)
        return
    data = source.read_bytes()
    if hashlib.sha256(data).hexdigest() != digest:
        print(f"Unrecognized {version.upper()} client. Keeping the prebuilt client without phase timing.", file=sys.stderr)
        return
    with tempfile.TemporaryDirectory(dir=target.parent) as scratch:
        exe = Path(scratch) / "text"
        subprocess.run([
            "clang++", "-std=c++17", "-O3", "-Wall", "-Wextra", "-Werror",
            *["-I" + d for d in includes], "-x", "c++", "-", "-Lv17/lib",
            "-Wl,-rpath,@executable_path/../../v17/lib", "-lmtmd", "-lllama",
            "-lggml", "-lggml-cpu", "-lggml-base", "-o", exe,
        ], cwd=root, input=instrument(data.decode()), text=True, check=True)
        exe.replace(target)
    print(f"Built {version.upper()} with opt-in phase timing.")


if __name__ == "__main__":
    build(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).absolute(), sys.argv[3] if len(sys.argv)>3 else "v21")
