#import "SSAIDrag.h"
@implementation SSAIDrag
+ (instancetype)begin:(UIGestureRecognizer *)g image:(BOOL)image {
    UIWindow *w=g.view.window; if (!w) return nil;
    CGPoint p=[g locationInView:w];
    CGFloat width=MIN(390,w.bounds.size.width-24);
    CGFloat y=p.y>CGRectGetMidY(w.bounds) ? MAX(w.safeAreaInsets.top+8,p.y-192) : MIN(CGRectGetHeight(w.bounds)-w.safeAreaInsets.bottom-124,p.y+55);
    SSAIDrag *d=[[self alloc] initWithFrame:CGRectMake((w.bounds.size.width-width)/2,y,width,116)];
    d.userInteractionEnabled=NO; d.origin=p;
    d.names=image ? @[@"图片解析",@"图片翻译",@"提取文字",@"百度识图",@"Lens",@"复制图片",@"问 AI",@"新对话"] : @[@"AI",@"AI 分词",@"翻译",@"总结",@"润色",@"解释",@"搜索",@"复制",@"分享",@"新对话"];
    SS17GlassBackdrop(d,24);
    NSMutableArray *targets=[NSMutableArray array];
    NSInteger n=d.names.count/2; CGFloat step=(width-12)/n;
    for (NSInteger i=0;i<(NSInteger)d.names.count;i++) {
        UILabel *l=[[UILabel alloc] initWithFrame:CGRectMake(6+i%n*step,6+i/n*52,step,52)];
        l.text=d.names[i]; l.font=[UIFont systemFontOfSize:15 weight:UIFontWeightMedium]; l.textAlignment=NSTextAlignmentCenter;
        l.adjustsFontSizeToFitWidth=YES; l.layer.cornerRadius=17; l.clipsToBounds=YES; [d addSubview:l]; [targets addObject:l];
    }
    d.targets=targets; [w addSubview:d]; return d;
}
- (NSString *)move:(UIGestureRecognizer *)g {
    if (!self.window || self.window!=g.view.window) { [self removeFromSuperview]; return nil; }
    CGPoint p=[g locationInView:self]; NSString *hit=nil;
    for (UILabel *l in _targets) {
        BOOL inside=CGRectContainsPoint(l.frame,p);
        l.backgroundColor=inside ? UIColor.systemBlueColor : UIColor.clearColor;
        l.textColor=inside ? UIColor.whiteColor : UIColor.labelColor;
        if (inside) hit=l.text;
    }
    if (g.state>=UIGestureRecognizerStateEnded) [self removeFromSuperview];
    return g.state==UIGestureRecognizerStateEnded ? hit : nil;
}
@end
