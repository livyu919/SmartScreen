// Included after the window safety checks.
static BOOL SSFront(UIView *v, UIWindow *w) {
    CGRect r = [v convertRect:v.bounds toView:w];
    r = CGRectIntersection(r,w.bounds);
    if (r.size.width < 120 || r.size.height < 80 || CGRectIsNull(r)) return NO;
    UIView *hit = [w hitTest:CGPointMake(CGRectGetMidX(r),CGRectGetMidY(r)) withEvent:nil];
    return [hit isDescendantOfView:v];
}

// Rank only the portion exposed by nested scrolling and clipping containers.
static void SSCollectWeb(UIView *v, UIWindow *w, CGRect clip, int depth, int *budget,
                         WKWebView **best, CGFloat *score) {
    if (--*budget < 0 || depth > 100 || v.hidden || v.alpha < .01) return;
    CGRect rect = CGRectIntersection(clip,[v convertRect:v.bounds toView:w]);
    if ([v isKindOfClass:NSClassFromString(@"WKWebView")]) {
        if (CGRectIsNull(rect) || rect.size.width < 120 || rect.size.height < 80) return;
        CGFloat area = rect.size.width * rect.size.height;
        if (area <= *score) return;
        for (int i = 1; i <= 3; i++) {
            CGPoint point = CGPointMake(CGRectGetMidX(rect),rect.origin.y + i * rect.size.height / 4);
            if (![[w hitTest:point withEvent:nil] isDescendantOfView:v]) return;
        }
        *best = (WKWebView *)v;
        *score = area;
        return;
    }
    if (v.clipsToBounds) clip = rect;
    if (CGRectIsEmpty(clip)) return;
    for (UIView *child in v.subviews.reverseObjectEnumerator) {
        SSCollectWeb(child,w,clip,depth+1,budget,best,score);
        if (*budget <= 0) break;
    }
}

static WKWebView *SSMainWeb(UIWindow *w, UIButton *ball) {
    int budget = 6000;
    CGFloat score = 0;
    WKWebView *best = nil;
    // The plugin's own button can cover a probe on a narrow embedded page.
    BOOL ignoreBall = ball && ball.window == w && !ball.hidden && ball.userInteractionEnabled;
    @try {
        if (ignoreBall) ball.userInteractionEnabled = NO;
        SSCollectWeb(w,w,w.bounds,0,&budget,&best,&score);
    } @finally {
        if (ignoreBall) ball.userInteractionEnabled = YES;
    }
    return budget > 0 ? best : nil;
}

static UIView *SSFind(UIView *v, UIWindow *w, BOOL comments, int *budget, int depth) {
    if (depth > 100 || --*budget < 0 || v.hidden || v.alpha < .01) return nil;
    if (!comments && [v isKindOfClass:NSClassFromString(@"WKWebView")] && SSFront(v,w)) return v;
    if (comments && ([v isKindOfClass:UITableView.class] || [v isKindOfClass:UICollectionView.class]) && SSFront(v,w)) {
        for (UIResponder *p = v; p && p != w; p = p.nextResponder) {
            if ([NSStringFromClass(p.class).lowercaseString containsString:@"comment"]) return v;
        }
        for (UIView *cell in [(UITableView *)v visibleCells])
            if ([NSStringFromClass(cell.class).lowercaseString containsString:@"comment"]) return v;
    }
    for (UIView *child in v.subviews.reverseObjectEnumerator) {
        UIView *found = SSFind(child,w,comments,budget,depth+1);
        if (found) return found;
        if (*budget <= 0) break;
    }
    return nil;
}

// No input values, frame traversal or page-world code. Check each glyph against the viewport.
static CGRect SSWebClip(WKWebView *web) {
    CGRect r = web.bounds;
    for (UIView *p = web.superview; p; p = p.superview)
        if (p.clipsToBounds || p == web.window) r = CGRectIntersection(r,[web convertRect:p.bounds fromView:p]);
    if (CGRectIsEmpty(r)) return CGRectZero;
    return CGRectMake((r.origin.x-web.bounds.origin.x)/web.bounds.size.width,(r.origin.y-web.bounds.origin.y)/web.bounds.size.height,r.size.width/web.bounds.size.width,r.size.height/web.bounds.size.height);
}
static NSString *SSArticleScript(void) {
    return @"(()=>{const d=document,b=d.body;if(!b||d.readyState==='loading')return false;if(!/^https?:$/.test(location.protocol)||d.querySelector('input[type=password],input[autocomplete*=cc-],input[autocomplete=one-time-code],input[autocomplete=current-password],[role=dialog]:not([hidden]):not([aria-hidden=true])')||d.activeElement?.matches('input,textarea,select,[role=textbox],iframe')||d.activeElement?.isContentEditable||/login|signin|checkout|payment|password|verify/i.test(location.pathname)||/登录|支付|验证码/.test(d.title))return null;"
    @"const vp=visualViewport,L=vp.offsetLeft+cx*vp.width,T=vp.offsetTop+cy*vp.height,R=L+cw*vp.width,B=T+ch*vp.height;let out=[],count=0,nodes=0;const range=d.createRange();"
    @"const selectors='article,[itemprop=articleBody],#js_content,.article-content,main,[role=main]';"
    @"const exclude='script,style,noscript,input,form,button,textarea,select,iframe,video,[role=textbox],[aria-hidden=true],[hidden],dialog,nav,aside,footer,template,details:not([open])';"
    @"const root=[.5,.3,.7].map(y=>d.elementFromPoint((L+R)/2,T+(B-T)*y)?.closest(selectors)).find(Boolean);"
    @"function safe(e){const s=getComputedStyle(e);return !e.matches(exclude)&&!e.isContentEditable&&s.display!='none'&&s.visibility=='visible'&&+s.opacity>=.1&&s.contentVisibility!='hidden'&&s.clipPath=='none'&&s.clip=='auto'&&s.filter=='none'&&(s.webkitTextSecurity||'none')=='none'&&s.webkitTextFillColor!='rgba(0, 0, 0, 0)'&&!['fixed','sticky'].includes(s.position)}"
    // Pass the visible intersection down the tree, not the entire text node's bounds.
    @"function clip(e,s,[l,t,r,b]){if(s.overflowX==='visible'&&s.overflowY==='visible')return [l,t,r,b];const q=e.getBoundingClientRect();"
    @"if(s.overflowX!=='visible'){l=Math.max(l,q.left);r=Math.min(r,q.right)}if(s.overflowY!=='visible'){t=Math.max(t,q.top);b=Math.min(b,q.bottom)}return l<r&&t<b?[l,t,r,b]:null}"
    @"function article(e,parent,depth){if(++nodes>9000||depth>80||count>=30000||!safe(e))return;const s=getComputedStyle(e),box=clip(e,s,parent);if(!box)return;"
    @"const block=!s.display.startsWith('inline')||e.tagName=='BR';if(block)out.push('\\n');for(const n of e.childNodes){if(count>=30000||nodes>9000)break;if(n.nodeType===1){article(n,box,depth+1);continue}if(n.nodeType!==3||!n.length)continue;"
    @"range.selectNodeContents(n);const q=range.getBoundingClientRect();if(!q.width||!q.height||q.right<=box[0]||q.bottom<=box[1]||q.left>=box[2]||q.top>=box[3])continue;out.push(visible(n,e,30000,box).replace(/\\s+/g,' '))}if(block)out.push('\\n')}"
    @"if(root){let box=[L,T,R,B];for(let p=root.parentElement;p&&p!==d.documentElement;p=p.parentElement){if(!safe(p))return null;box=clip(p,getComputedStyle(p),box);if(!box)return ''}article(root,box,0);return out.join('').replace(/ *\\n[ \\n]*/g,'\\n').trim()}"
    @"function visible(n,e,limit,box){const [left,top,right,bottom]=box||[L,T,R,B];let line='';"
    @"function read(a,z){if(a>=z||count>=limit)return;"
    @"if(z-a>48){range.setStart(n,a);range.setEnd(n,z);const q=range.getBoundingClientRect();"
    @"if(q.bottom<=top||q.top>=bottom||q.right<=left||q.left>=right)return;"
    @"const mid=Math.floor((a+z)/2);read(a,mid);read(mid,z);return;}"
    @"for(let i=a;i<z&&count<limit;i++){range.setStart(n,i);range.setEnd(n,i+1);const r=range.getBoundingClientRect();"
    @"if(r.width>0&&r.height>0&&r.left>=left&&r.right<=right&&r.top>=top&&r.bottom<=bottom&&d.elementFromPoint(r.left+r.width/2,r.top+r.height/2)===e){line+=n.substringData(i,1);count++;}"
    @"else if(line&&!line.endsWith(' '))line+=' ';}}"
    @"read(0,n.length);return line}"
    @"function walk(e){if(++nodes>3000||count>=5000||e.matches('script,style,noscript,input,form,button,textarea,select,iframe,video,[role=textbox],[aria-hidden=true]')||e.isContentEditable)return;"
    @"let s=getComputedStyle(e);if(s.visibility!='visible'||s.display=='none'||+s.opacity<0.1||(s.getPropertyValue('-webkit-text-security')||'none')!='none'||s.webkitTextFillColor=='rgba(0, 0, 0, 0)')return;"
    @"for(let n of e.childNodes){if(count>=5000||nodes>3000)return;if(n.nodeType==1){walk(n);continue}if(n.nodeType!=3||!n.length)continue;range.selectNodeContents(n);let box=range.getBoundingClientRect();if(box.bottom<T||box.top>B||box.left>R||box.right<L)continue;const line=visible(n,e,5000).trim();if(line)out.push(line)}}walk(b);return out.join('\\n')})()";
}
