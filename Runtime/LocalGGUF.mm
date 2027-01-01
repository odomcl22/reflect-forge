// Resident llama.cpp worker. Only the parent holds the two pipe ends.
#import <Foundation/Foundation.h>
#include "chat.h"
#include "log.h"
#include <algorithm>
#include <iostream>

using Clock = std::chrono::steady_clock;
using Tokens = std::vector<llama_token>;
static long long elapsed(Clock::time_point start) {
    return std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now()-start).count();
}
static void emit(NSDictionary *event) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:event options:0 error:nil];
    printf("REFLECT %.*s\n", (int)data.length, (const char *)data.bytes);
    fflush(stdout);
}

// A hybrid model cannot necessarily roll its recurrent state back by deleting
// KV entries. Save complete sequence checkpoints, never just a token count.
// They live only in this process and contain no sampled response tokens.
struct Snapshot {
    Tokens prefix;
    std::vector<uint8_t> state;
    bool matches(const Tokens &input) const {
        return !state.empty() && prefix.size()<input.size() &&
               std::equal(prefix.begin(),prefix.end(),input.begin());
    }
    bool restore(llama_context *ctx) const {
        return llama_state_seq_set_data(ctx,state.data(),state.size(),0)==state.size() &&
               llama_memory_seq_pos_max(llama_get_memory(ctx),0)==(int)prefix.size()-1;
    }
    void save(llama_context *ctx,const Tokens &input,int n,size_t limit) {
        *this={};
        size_t size=llama_state_seq_get_size(ctx,0);
        if (!size || size>limit) return;
        state.resize(size);
        if (llama_state_seq_get_data(ctx,state.data(),size,0)!=size) { *this={}; return; }
        prefix.assign(input.begin(),input.begin()+n);
    }
};

struct PromptCache {
    static constexpr size_t limit=32*1024*1024;
    std::string scope;
    Snapshot preamble, turn;
    int start(llama_context *ctx,NSString *key,const Tokens &input) {
        std::string next;
        if ([key isKindOfClass:NSString.class] && key.length && [key lengthOfBytesUsingEncoding:NSUTF8StringEncoding]<=256)
            next.assign(key.UTF8String,[key lengthOfBytesUsingEncoding:NSUTF8StringEncoding]);
        auto memory=llama_get_memory(ctx);
        bool reset=next.empty() || scope!=next;
        llama_memory_clear(memory,reset);
        if (reset) {
            *this={};
            scope=std::move(next);
            return 0;
        }
        for (auto saved:{&turn,&preamble}) {
            if (!saved->matches(input)) { *saved={}; continue; }
            if (saved->restore(ctx)) return (int)saved->prefix.size();
            // Failed restoration may have partially modified recurrent state.
            llama_memory_clear(memory,true);
            *saved={};
        }
        return 0;
    }
};

struct Worker {
    llama_model *model;
    llama_context *ctx;
    const llama_vocab *vocab;
    common_batch batch;
    common_chat_templates_ptr templates;
    PromptCache cache;
    bool qwen3;
    Worker(llama_model *m,llama_context *c):model(m),ctx(c),vocab(llama_model_get_vocab(m)),batch(c) {
        char arch[128]={};
        llama_model_meta_val_str(model,"general.architecture",arch,sizeof(arch));
        qwen3=!strncmp(arch,"qwen3",5);
        // LFM3 needs its actual Jinja program, including local customizations.
        // The C shorthand for ChatML drops its prompt-specific system text.
        if (std::string(arch)=="lfm3") {
            templates=common_chat_templates_init(model,"");
            if (!templates) throw std::runtime_error("LFM3 template");
        }
    }
    bool decode(const llama_token *ids,int start,int count) {
        batch.clear();
        for (int i=0;i<count;++i) batch.add(ids[i],start+i,0,i==count-1);
        return llama_process(ctx,LLAMA_PROCESS_TYPE_DECODE,batch.get())==0;
    }
    NSString *generate(NSDictionary *req) {
        auto start=Clock::now();
        NSArray *messages=req[@"messages"];
        if (![messages isKindOfClass:NSArray.class] || !messages.count) return @"Missing messages.";
        std::vector<llama_chat_message> turns;
        for (id m in messages) {
            if (![m isKindOfClass:NSDictionary.class] || ![@[@"user",@"system",@"assistant"] containsObject:m[@"role"]] ||
                ![m[@"content"] isKindOfClass:NSString.class]) return @"Invalid message.";
            NSString *content=m[@"content"];
            if (!content.UTF8String || strlen(content.UTF8String)!=[content lengthOfBytesUsingEncoding:NSUTF8StringEncoding])
                return @"Invalid text in GGUF message.";
            turns.push_back({[m[@"role"] UTF8String],content.UTF8String});
        }
        std::unique_ptr<common_chat_session> session;
        Tokens tokens;
        int preamble=0;
        const int window=llama_n_ctx(ctx);
        if (templates) {
            common_chat_templates_inputs input;
            input.enable_thinking=false;
            input.reasoning_format=COMMON_REASONING_FORMAT_DEEPSEEK;
            for (const auto &turn:turns) {
                auto &message=input.messages.emplace_back();
                message.role=turn.role;
                message.content=turn.content;
            }
            session=std::make_unique<common_chat_session>(templates.get(),vocab,input);
            // Treat literal user text as text, not as role or end markers.
            for (const auto &part:session->prompt().parts) {
                if (part.text.empty()) continue;
                if (part.is_input()) preamble=(int)tokens.size();
                if (part.text.size()>1024*1024) return @"GGUF prompt is too long.";
                auto ids=common_tokenize(vocab,part.text,tokens.empty(),!part.is_input());
                tokens.insert(tokens.end(),ids.begin(),ids.end());
                if (tokens.size()>(size_t)window) break;
            }
        } else {
            // Keep the existing text templates for other architectures.
            auto tmpl=llama_model_chat_template(model,nullptr);
            std::string prompt(1024*1024,0);
            int n=llama_chat_apply_template(tmpl?tmpl:"chatml",turns.data(),turns.size(),true,prompt.data(),prompt.size());
            if (n<=0 || n>(int)prompt.size()) return @"Unsupported chat template or oversized prompt. Try a compatible server under llama.cpp.";
            prompt.resize(n);
            if (qwen3 && prompt.find("<|im_start|>assistant\n",prompt.size()>24?prompt.size()-24:0)!=std::string::npos)
                prompt+="<think>\n\n</think>\n\n";
            tokens=common_tokenize(vocab,prompt,true,true);
        }
        int count=(int)tokens.size();
        if (count<=0 || count>window-64) return @"Input exceeds the GGUF context. Shorten the request or reduce the conversation budget.";
        int cached=cache.start(ctx,req[@"cacheScope"],tokens);
        int pos=cached;
        auto process=[&](int end) {
            while (pos<end) {
                int n=std::min((int)llama_n_batch(ctx),end-pos);
                if (!decode(tokens.data()+pos,pos,n)) return false;
                pos+=n;
            }
            return true;
        };
        if (!cache.scope.empty()) {
            // Reuse a repeated template or conversation, then a longer prompt
            // if the next turn appends to it. Always recompute the last logits.
            if (preamble>=16 && preamble>pos && preamble<count) {
                cache.turn={};
                if (!process(preamble)) return @"GGUF prompt processing failed.";
                cache.preamble.save(ctx,tokens,pos,PromptCache::limit);
            }
            if (count-6>=pos+32) {
                if (!process(count-6)) return @"GGUF prompt processing failed.";
                cache.turn.save(ctx,tokens,pos,PromptCache::limit-cache.preamble.state.size());
            }
        }
        if (!process(count)) return @"GGUF prompt processing failed.";
        llama_synchronize(ctx);
        long long promptMS=elapsed(start);
        auto generation=Clock::now();
        llama_sampler_ptr sampler(llama_sampler_init_greedy());
        std::string bytes;
        size_t sent=0;
        const int maxTokens = [req[@"maxTokens"] isKindOfClass:NSNumber.class]
            ? std::clamp([req[@"maxTokens"] intValue], 1, 4096) : 4096;
        for (int i=0;i<std::min(maxTokens,window-count);++i) @autoreleasepool {
            llama_token t=llama_sampler_sample(sampler.get(),ctx,-1);
            bool done=llama_vocab_is_eog(vocab,t);
            std::string piece=done?"":common_token_to_piece(vocab,t,session!=nullptr);
            if (session) {
                common_chat_input delta;
                delta.append(piece,t);
                // Only stream visible content. The parser owns hidden tags.
                auto &msg=done?session->finish():session->feed(delta);
                if (msg.content.size()<sent) return @"Invalid GGUF stream.";
                piece=msg.content.substr(sent);
                sent=msg.content.size();
            }
            bytes+=piece;
            if (!bytes.empty()) {
                NSString *s=[[NSString alloc] initWithBytes:bytes.data() length:bytes.size() encoding:NSUTF8StringEncoding];
                if (s) {emit(@{@"token":s}); bytes.clear();}
                else if (bytes.size()>8 || done) return @"Invalid UTF-8 in GGUF reply.";
            }
            if (done) {
                emit(@{@"done":@YES,@"promptMS":@(promptMS),@"generateMS":@(elapsed(generation)),
                       @"promptTokens":@(count),@"generatedTokens":@(i),@"cachedTokens":@(cached)});
                return nil;
            }
            if (!decode(&t,count+i,1)) return @"GGUF decoding failed.";
        }
        return @"Reached the GGUF response limit. Request a smaller step.";
    }
};
int main(int argc,char **argv) {
    @autoreleasepool {
        if (argc!=2) return 2;
        auto start=Clock::now();
        llama_log_set([](ggml_log_level,const char *,void *){},nullptr);
        common_log_set_stdo(common_log_main(),false);
        llama_backend_init();
        try {
            auto mp=llama_model_default_params();
            mp.n_gpu_layers=99;
            llama_model_ptr model(llama_model_load_from_file(argv[1],mp));
            if (!model) {emit(@{@"error":@"Cannot load GGUF. Check the weights, architecture and available memory."});return 1;}
            auto cp=llama_context_default_params();
            cp.n_ctx=std::min(8192u,(unsigned)llama_model_n_ctx_train(model.get()));
            cp.n_threads=cp.n_threads_batch=4;
            llama_context_ptr ctx(llama_init_from_model(model.get(),cp));
            if (!ctx) {emit(@{@"error":@"Cannot allocate GGUF context."});return 1;}
            Worker worker(model.get(),ctx.get());
            emit(@{@"ready":@YES,@"loadMS":@(elapsed(start))});
            std::string line;
            while (std::getline(std::cin,line)) @autoreleasepool {
                NSData *data=[NSData dataWithBytes:line.data() length:line.size()];
                id req=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                NSString *problem=nil;
                try {problem=worker.generate([req isKindOfClass:NSDictionary.class]?req:nil);}
                catch (...) {problem=@"GGUF could not render the template or generate a response.";}
                if (problem) {
                    worker.cache={};
                    llama_memory_clear(llama_get_memory(ctx.get()),true);
                    emit(@{@"error":problem});
                }
            }
        } catch (...) {
            emit(@{@"error":@"Cannot initialize the GGUF worker. Check its chat template and available memory."});
            return 1;
        }
        llama_backend_free();
    }
}
