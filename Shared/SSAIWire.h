#pragma once
#import <Foundation/Foundation.h>
static inline NSArray *SSProviders(void) {
    return @[
        @[@"元宝搜索 API",@"https://api.wsa.cloud.tencent.com/SearchPro"],
        @[@"元宝联网问答 Agent",@"https://agentapi.tybas.cloud.tencentcs.com/openapi/v1"],
        @[@"豆包开放平台 · 火山方舟",@"https://ark.cn-beijing.volces.com/api/v3"],
        @[@"火山引擎 API · 方舟接入点",@"https://ark.cn-beijing.volces.com/api/v3"],
        @[@"通义千问 · 百炼",@"https://dashscope.aliyuncs.com/compatible-mode/v1"],
        @[@"DeepSeek",@"https://api.deepseek.com/v1"],
        @[@"智谱 GLM",@"https://open.bigmodel.cn/api/paas/v4"],
        @[@"硅基流动",@"https://api.siliconflow.cn/v1"],
        @[@"Google AI Studio · OpenAI 兼容",@"https://generativelanguage.googleapis.com/v1beta/openai"],
        @[@"Google Gemini · 原生",@"https://generativelanguage.googleapis.com/v1beta"],
        @[@"Anthropic API",@"https://api.anthropic.com/v1"],
        @[@"OpenRouter",@"https://openrouter.ai/api/v1"],
        @[@"xAI · Grok",@"https://api.x.ai/v1"],
        @[@"OpenCode Go · Chat Completions",@"https://opencode.ai/zen/go/v1"],
        @[@"OpenCode Zen · Chat Completions",@"https://opencode.ai/zen/v1"],
        @[@"Kimi Code · API Key",@"https://api.kimi.com/coding/v1"],
        @[@"OpenAI",@"https://api.openai.com/v1"],
        @[@"自定义 OpenAI 兼容地址",@""]];
}
static inline NSString *SSWireKind(NSString *base) {
    if (![base isKindOfClass:NSString.class]) return @"invalid";
    NSURL *u=[NSURL URLWithString:base]; NSString *h=u.host.lowercaseString;
    if ([h isEqual:@"api.wsa.cloud.tencent.com"]) return @"search";
    if ([h isEqual:@"agentapi.tybas.cloud.tencentcs.com"]) return @"agent";
    if ([h isEqual:@"api.anthropic.com"] || [h isEqual:@"api.kimi.com"] || [u.path hasSuffix:@"/anthropic/v1"]) return @"anthropic";
    if ([h isEqual:@"generativelanguage.googleapis.com"] && ![u.path hasSuffix:@"/openai"]) return @"gemini";
    return @"openai";
}
static inline NSString *SSWireString(id s){return [s isKindOfClass:NSString.class]?s:nil;}
static inline NSDictionary *SSWireDict(id d){return [d isKindOfClass:NSDictionary.class]?d:nil;}
static inline NSArray *SSWireArray(id a){return [a isKindOfClass:NSArray.class]?a:nil;}
static inline BOOL SSWireSafe(NSString *v,NSUInteger limit){
    return SSWireString(v).length && [v lengthOfBytesUsingEncoding:NSUTF8StringEncoding]<=limit && [v rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location==NSNotFound;
}
static inline NSMutableURLRequest *SSWireMediaRequest(NSString *base,NSString *key,NSString *model,BOOL list,NSString *prompt,NSString *text,NSData *jpeg,NSArray *history,BOOL video,NSString **issue){
    NSString *kind=SSWireKind(base);
    BOOL search=[kind isEqual:@"search"], agent=[kind isEqual:@"agent"], anth=[kind isEqual:@"anthropic"], gem=[kind isEqual:@"gemini"];
    NSURLComponents *c=[NSURLComponents componentsWithString:base];
    if (![c.scheme.lowercaseString isEqual:@"https"] || !c.host.length || c.user || c.password || c.query || c.fragment || !c.URL || !SSWireSafe(key,4096) || ![key canBeConvertedToEncoding:NSASCIIStringEncoding]) { *issue=@"请检查 HTTPS 地址及 API Key"; return nil; }
    if(list && (search || agent)){*issue=search?@"元宝搜索无需选择模型。":@"请填写腾讯云控制台的 Agent ID。";return nil;}
    if(!list && !search && !SSWireSafe(model,200)){*issue=agent?@"请填写 Agent ID":@"请先填写模型或接入点 ID";return nil;}
    if(gem && [model hasPrefix:@"models/"]) model=[model substringFromIndex:7];
    if(gem && !list && (!model.length || [model rangeOfString:@"[^a-zA-Z0-9_.-]" options:NSRegularExpressionSearch].location!=NSNotFound || [model hasPrefix:@"."])) { *issue=@"Gemini 模型 ID 无效"; return nil; }
    NSString *path=list?@"models":anth?@"messages":gem?[NSString stringWithFormat:@"models/%@:generateContent",model]:@"chat/completions";
    NSURL *url=search?c.URL:[c.URL URLByAppendingPathComponent:path];
    NSMutableURLRequest *r=[NSMutableURLRequest requestWithURL:url]; r.timeoutInterval=60;
    if(anth){[r setValue:key forHTTPHeaderField:@"x-api-key"];[r setValue:@"2023-06-01" forHTTPHeaderField:@"anthropic-version"];}
    else if(gem)[r setValue:key forHTTPHeaderField:@"x-goog-api-key"];
    else [r setValue:[@"Bearer " stringByAppendingString:key] forHTTPHeaderField:@"Authorization"];
    [r setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    if(list){r.HTTPMethod=@"GET";return r;}
    if(video && (!gem || !jpeg.length || history.count)){*issue=@"视频需要 Gemini 原生接口和有效片段";return nil;}
    if(!SSWireString(text) || text.length>12000 || jpeg.length>(video?5900000:1000000) || history.count>8 || (!text.length && !jpeg.length)){*issue=@"请输入问题，或提供图片";return nil;}
    if(search && !text.length){*issue=@"联网搜索需要问题文字";return nil;}
    if(search || agent){
        if(jpeg.length){*issue=@"元宝搜索和联网问答只接受文本，请先提取图片文字。";return nil;}
        for(NSDictionary *turn in history) if(turn[@"jpeg"]){*issue=@"请新建纯文字对话。";return nil;}
    }
    NSMutableArray *messages=[NSMutableArray array];
    if (!anth && !gem && !agent && !search && prompt.length) [messages addObject:@{@"role":@"system",@"content":prompt}];
    void (^add)(NSString *,NSData *,BOOL)=^(NSString *q,NSData *image,BOOL assistant){
        NSString *role=assistant?(gem?@"model":@"assistant"):@"user";
        NSMutableArray *parts=[NSMutableArray array];
        if(q.length)[parts addObject:gem?@{@"text":q}:@{@"type":@"text",@"text":q}];
        if(image.length){
            NSString *b=[image base64EncodedStringWithOptions:0];
            if(gem)[parts addObject:@{@"inlineData":@{@"mimeType":(video ? @"video/mp4" : @"image/jpeg"),@"data":b}}];
            else if(anth)[parts addObject:@{@"type":@"image",@"source":@{@"type":@"base64",@"media_type":@"image/jpeg",@"data":b}}];
            else [parts addObject:@{@"type":@"image_url",@"image_url":@{@"url":[@"data:image/jpeg;base64," stringByAppendingString:b]}}];
        }
        if(gem)[messages addObject:@{@"role":role,@"parts":parts}];
        else [messages addObject:@{@"role":role,@"content":image.length?(id)parts:(id)(q?:@"")}];
    };
    if(!search){
        for(NSDictionary *turn in history){add(turn[@"text"],turn[@"jpeg"],NO);add(turn[@"answer"],nil,YES);}
        add(agent && prompt.length ? [NSString stringWithFormat:@"%@\n\n%@",prompt,text]:text,jpeg,NO);
    }
    NSDictionary *body;
    if(search)body=@{@"Query":text};
    else if(agent){
        if(![model canBeConvertedToEncoding:NSASCIIStringEncoding] || [model rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location!=NSNotFound){*issue=@"Agent ID 格式错误";return nil;}
        [r setValue:model forHTTPHeaderField:@"X-Agent-Id"];
        body=@{@"messages":messages,@"stream":@NO,@"web_search_options":@{@"search_mode":@"force"},@"citation":@{@"enabled":@YES}};
    } else if(anth)body=@{@"messages":messages,@"system":prompt?:@"",@"model":model,@"max_tokens":@2048};
    else if(gem)body=@{@"contents":messages,@"systemInstruction":@{@"parts":@[@{@"text":prompt?:@""}]}};
    else body=@{@"messages":messages,@"model":model,@"stream":@NO};
    r.HTTPMethod=@"POST";[r setValue:@"application/json; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
    r.HTTPBody=[NSJSONSerialization dataWithJSONObject:body options:0 error:NULL];
    if (!r.HTTPBody.length || r.HTTPBody.length>(agent?1000000:8000000)){*issue=@"请求过大，请减少上下文";return nil;}
    return r;
}
static inline NSMutableURLRequest *SSWireRequest(NSString *base,NSString *key,NSString *model,BOOL list,NSString *prompt,NSString *text,NSData *jpeg,NSArray *history,NSString **issue){
    return SSWireMediaRequest(base,key,model,list,prompt,text,jpeg,history,NO,issue);
}
static inline id SSWireResult(NSData *data,NSString *base,BOOL list,NSString **issue){
    NSString *kind=SSWireKind(base);
    if(!data.length || data.length>4194304){*issue=@"响应为空或过大";return nil;}
    NSDictionary *j=SSWireDict([NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]);
    if(!j || j[@"error"] || SSWireDict(j[@"Response"])[@"Error"]){*issue=@"接口拒绝请求或返回格式不正确，请核对开通状态及权限。";return nil;}
    BOOL gem=[kind isEqual:@"gemini"];
    if(list){
        NSMutableOrderedSet *ids=[NSMutableOrderedSet orderedSet];
        for(id item in SSWireArray(j[gem?@"models":@"data"])){
            NSDictionary *d=SSWireDict(item);
            if(gem && d[@"supportedGenerationMethods"] && ![SSWireArray(d[@"supportedGenerationMethods"]) containsObject:@"generateContent"])continue;
            NSString *m=SSWireString(d[gem?@"name":@"id"]);
            if(gem && [m hasPrefix:@"models/"])m=[m substringFromIndex:7];
            if(SSWireSafe(m,120))[ids addObject:m];
            if(ids.count==512)break;
        }
        if(ids.count)return ids.array;
        *issue=@"没有获取到模型，请手动填写模型 ID。";return nil;
    }
    NSMutableArray *lines=[NSMutableArray array];
    NSDictionary *choice=SSWireDict(SSWireArray(j[@"choices"]).firstObject);
    NSDictionary *msg=SSWireDict(choice[@"message"]);
    BOOL search=[kind isEqual:@"search"];
    if(!search){
        id content=msg[@"content"];
        if(gem)content=SSWireDict(SSWireDict(SSWireArray(j[@"candidates"]).firstObject)[@"content"])[@"parts"];
        if([kind isEqual:@"anthropic"])content=j[@"content"];
        if(SSWireString(content).length)[lines addObject:content];
        for(id raw in SSWireArray(content)){
            NSDictionary *part=SSWireDict(raw);
            if(![part[@"thought"] isEqual:@YES] && SSWireString(part[@"text"]).length)[lines addObject:part[@"text"]];
        }
        if(!lines.count){*issue=@"没有返回文本，请检查模型及接口类型。";return nil;}
    }
    if(search || [kind isEqual:@"agent"]){
        NSArray *refs=SSWireArray(search?SSWireDict(j[@"Response"])[@"Pages"]:msg[@"references"]);
        NSUInteger i=0;
        for(id raw in refs){
            NSDictionary *d=SSWireString(raw)?SSWireDict([NSJSONSerialization JSONObjectWithData:[raw dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL]):SSWireDict(raw);
            NSString *url=SSWireString(d[@"url"]),*title=SSWireString(d[@"title"]),*passage=SSWireString(d[@"passage"]);
            if(!url.length && !title.length && !passage.length)continue;
            i++; [lines addObject:[NSString stringWithFormat:@"[%@] %@",[d[@"index"] isKindOfClass:NSNumber.class]?d[@"index"]:@(i),title?:@"网页"]];
            if(search && passage.length)[lines addObject:[passage substringToIndex:MIN(passage.length,350)]];
            if([url hasPrefix:@"https://"] || [url hasPrefix:@"http://"])[lines addObject:url];
            if(i>=15)break;
        }
    }
    NSString *answer=[lines componentsJoinedByString:@"\n"];
    if(answer.length && [answer lengthOfBytesUsingEncoding:NSUTF8StringEncoding]<=60000)return answer;
    *issue=answer.length?@"回答过长":@"没有搜索结果";return nil;
}
