"""One MLX-LM instance per explicitly opened local model. No TCP listener."""
import json
import os
from pathlib import Path
import sys

channel = sys.stdout
sys.stdout = sys.stderr

def emit(**payload):
    channel.write("REFLECT " + json.dumps(payload, ensure_ascii=True) + "\n")
    channel.flush()

def load_local():
    from mlx_lm import load, stream_generate
    from mlx_lm.sample_utils import make_sampler
    base = Path(sys.argv[1])
    adapter = sys.argv[2] if len(sys.argv) > 2 else ""
    if not base.is_absolute() or not (base / "config.json").is_file():
        raise ValueError("Choose an MLX model folder containing config.json.")
    if not any(base.glob("model*.safetensors")):
        raise ValueError("Choose a folder containing MLX safetensors weights.")
    if adapter and (not Path(adapter).is_absolute() or not (Path(adapter)/"adapters.safetensors").is_file()):
        raise ValueError("Select the output folder with adapters.safetensors or clear the adapter.")
    config = json.loads((base / "config.json").read_text())
    if config.get("model_file"):
        raise ValueError("Reflect Forge only supports built-in model architectures.")
    model, tokenizer = load(str(base), adapter_path=adapter or None,
                            tokenizer_config={"trust_remote_code":False, "local_files_only":True},
                            trust_remote_code=False)
    window = int(config.get("max_position_embeddings") or 8192)

    def respond(messages, maximum=3072):
        if getattr(tokenizer,"chat_template",None):
            prompt = tokenizer.apply_chat_template(messages, add_generation_prompt=True,
                                                   tokenize=False, enable_thinking=False)
            tokens = tokenizer.encode(prompt, add_special_tokens=False)
        else:
            prompt = "\n".join(m["role"].capitalize()+": "+m["content"] for m in messages)
            tokens = tokenizer.encode(prompt+"\nAssistant:")
        if len(tokens) > min(window - 64, 16384):
            raise ValueError("Too much input for this model. Reduce the history budget or attachment size.")
        limit = min(3072, max(1, int(maximum)), window-len(tokens))
        for response in stream_generate(model,tokenizer,prompt=tokens,max_tokens=limit,
                                        sampler=make_sampler(temp=0.0)):
            if response.text:
                emit(token=response.text)
            if response.finish_reason == "length":
                raise ValueError("Reached the MLX response limit. Ask for a smaller change.")
        emit(done=True)
    return respond

if __name__=="__main__":
    try:
        respond = load_local()
    except Exception as exc:
        emit(error="MLX startup failed. "+str(exc)[:900])
        sys.exit(1)
    emit(ready=True)
    for line in sys.stdin:
        try:
            request = json.loads(line)
            respond(request["messages"], request.get("maxTokens", 3072))
        except Exception as exc:
            emit(error=str(exc)[:900] or type(exc).__name__)
