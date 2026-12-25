#import "SSScanSelection.h"
#import "SSSelectionGeometry.h"
#import "Panel.h"
#import <Vision/Vision.h>
#import <QuartzCore/QuartzCore.h>

@interface SS17ScanLine ()
@property(nonatomic,copy) NSData *boundaries;
@property(nonatomic) NSUInteger count;
@end

@implementation SS17ScanLine
+ (instancetype)webLine:(NSArray *)row {
    if (row.count != 6) return nil;
    NSString *s = row[0]; NSArray *ends = row[5];
    CGRect box = CGRectMake([row[1] doubleValue],[row[2] doubleValue],[row[3] doubleValue],[row[4] doubleValue]);
    if (!s.length || ends.count != s.length || CGRectIsEmpty(box)) return nil;
    SS17ScanLine *line = [SS17ScanLine new];
    line->_text = s.copy; line->_box = box;
    NSMutableData *data = [NSMutableData dataWithLength:(s.length+1)*sizeof(SSGlyphStop)];
    SSGlyphStop *stops = data.mutableBytes;
    NSUInteger n = 0;
    for (NSUInteger i=0; i<s.length;) {
        i = NSMaxRange([s rangeOfComposedCharacterSequenceAtIndex:i]);
        stops[++n] = (SSGlyphStop){[ends[i-1] doubleValue],i};
    }
    line.boundaries = data; line.count = n;
    return line;
}
+ (instancetype)lineForCandidate:(VNRecognizedText *)candidate box:(CGRect)box {
    NSString *s = candidate.string;
    box = CGRectIntersection(box,CGRectMake(0,0,1,1));
    if (!s.length || CGRectIsEmpty(box)) return nil;
    SS17ScanLine *line = [SS17ScanLine new];
    line->_text = s.copy; line->_box = box;
    NSMutableData *data = [NSMutableData dataWithLength:(s.length+1)*sizeof(SSGlyphStop)];
    SSGlyphStop *stops = data.mutableBytes;
    NSDictionary *style = @{NSFontAttributeName:[UIFont systemFontOfSize:17]};
    NSUInteger n = 0;
    for (NSUInteger pos = 0; pos < s.length;) {
        NSRange r = [s rangeOfComposedCharacterSequenceAtIndex:pos];
        NSString *unit = [s substringWithRange:r];
        CGFloat width = MAX(1,[unit sizeWithAttributes:style].width);
        pos = NSMaxRange(r);
        stops[n+1] = (SSGlyphStop){stops[n].x+width,pos};
        n++;
    }
    for (NSUInteger i = 1; i <= n; i++) stops[i].x /= stops[n].x;
    // Accurate Vision can report a whole word for one character. Only use a
    // split when both adjacent ranges agree, otherwise retain measured advances.
    NSUInteger step = MAX(1,(n+5)/6);
    for (NSUInteger i = step; i < n; i += step) {
        NSRange a = NSMakeRange(stops[i-1].offset,stops[i].offset-stops[i-1].offset);
        NSRange b = NSMakeRange(stops[i].offset,stops[i+1].offset-stops[i].offset);
        VNRectangleObservation *before = nil, *after = nil;
        @try {
            before = [candidate boundingBoxForRange:a error:NULL];
            after = [candidate boundingBoxForRange:b error:NULL];
        } @catch (__unused NSException *exception) {
            // Keep the measured advances for models without reliable range geometry.
            break;
        }
        if (!before || !after) continue;
        CGFloat left = CGRectGetMaxX(before.boundingBox), right = CGRectGetMinX(after.boundingBox);
        if (right < left-box.size.width*.005 || right-left > box.size.width*.08) continue;
        CGFloat mark = ((left+right)*.5-box.origin.x)/box.size.width;
        if (mark > stops[i-1].x && mark < stops[i+1].x && fabs(mark-stops[i].x)<.05) stops[i].x = mark;
    }
    data.length = (n+1)*sizeof(SSGlyphStop);
    line.boundaries = data; line.count = n;
    return line;
}
@end

@implementation SS17ScanSelection {
    NSArray<SS17ScanLine *> *_rows;
    UIImage *_page;
    UIView *_menu;
    __weak UIView *_menuButtons;
    BOOL _active, _tracking, _moving, _handleDrag, _startedOnLine;
    BOOL _previousActive;
    SSSpan _span, _previous;
    SSMark _anchor, _movingMark;
    CGPoint _start, _finger, _fineOffset;
    NSUInteger _pressTicket;
    UISelectionFeedbackGenerator *_feedback;
    CFTimeInterval _lastTick;
}
- (instancetype)initWithFrame:(CGRect)frame screenshot:(UIImage *)image rows:(NSArray<SS17ScanLine *> *)rows {
    if ((self = [super initWithFrame:frame])) {
        _rows = rows.copy; _page = image;
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.backgroundColor = UIColor.clearColor; self.opaque = NO;
        self.contentMode = UIViewContentModeRedraw; self.exclusiveTouch = YES;
        _allowsTranslation = YES;
    }
    return self;
}
- (void)setAllowsTranslation:(BOOL)allowed {
    if (allowed == _allowsTranslation) return;
    _allowsTranslation = allowed;
    if (_active && !_tracking) [self showMenu];
}
- (void)clearSelection {
    if (self.selectionInterrupted) self.selectionInterrupted();
    _pressTicket++; _active = _tracking = _moving = NO;
    self.edgeAccessory.alpha = 1;
    _feedback = nil;
    [_menu removeFromSuperview]; _menu = nil;
    [self setNeedsDisplay];
}
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window) [self clearSelection];
}
- (CGRect)lineRect:(NSUInteger)i {
    CGSize size = self.bounds.size;
    return CGRectApplyAffineTransform(_rows[i].box,CGAffineTransformMakeScale(size.width,size.height));
}
- (CGRect)selectedRect:(NSUInteger)i {
    SS17ScanLine *line = _rows[i];
    size_t a,b;
    if (!SSRowPart(_span,i,line.count,&a,&b)) return CGRectZero;
    const SSGlyphStop *stops = line.boundaries.bytes;
    CGRect r = [self lineRect:i];
    r.origin.x += r.size.width*stops[a].x;
    r.size.width *= stops[b].x-stops[a].x;
    return CGRectInset(r,-.5,-1);
}
- (NSString *)selectedText {
    if (!_active) return @"";
    NSMutableArray<NSString *> *strings = [NSMutableArray array];
    for (NSUInteger i = _span.start.row; i <= _span.end.row; i++) {
        SS17ScanLine *line = _rows[i];
        size_t a,b;
        if (!SSRowPart(_span,i,line.count,&a,&b)) continue;
        const SSGlyphStop *stops = line.boundaries.bytes;
        NSRange range = NSMakeRange(stops[a].offset,stops[b].offset-stops[a].offset);
        [strings addObject:[line.text substringWithRange:range]];
    }
    return [strings componentsJoinedByString:@"\n"];
}

- (CGPoint)knob:(BOOL)leading {
    CGRect r = [self selectedRect:leading ? _span.start.row : _span.end.row];
    return leading ? CGPointMake(CGRectGetMinX(r),CGRectGetMinY(r)-4) : CGPointMake(CGRectGetMaxX(r),CGRectGetMaxY(r)+4);
}
- (NSInteger)handleAt:(CGPoint)p {
    if (!_active) return 0;
    CGPoint a = [self knob:YES], b = [self knob:NO];
    CGFloat da = hypot(a.x-p.x,a.y-p.y), db = hypot(b.x-p.x,b.y-p.y);
    if (MIN(da,db)>18) return 0;
    return da <= db ? -1 : 1;
}
- (SSMark)markAt:(CGPoint)point dragging:(BOOL)dragging {
    NSUInteger best = NSNotFound;
    CGFloat distance = CGFLOAT_MAX;
    for (NSUInteger i = 0; i < _rows.count; i++) {
        CGRect r = [self lineRect:i];
        if (CGRectIsEmpty(r)) continue;
        CGFloat dx = MAX(0, MAX(CGRectGetMinX(r)-point.x,point.x-CGRectGetMaxX(r)));
        CGFloat dy = MAX(0, MAX(CGRectGetMinY(r)-point.y,point.y-CGRectGetMaxY(r)));
        if (!dragging && (dx > (_page ? 6 : 10) || dy > (_page ? 5 : 8))) continue;
        // Favor the current baseline when dragging through the ragged end of a line.
        CGFloat d = hypot(MIN(45,dx),dy*4) + .08*fabs(point.y-CGRectGetMidY(r));
        if (!_page && dragging) {
            d = hypot(MIN(22,dx),dy*5) + .25*fabs(point.y-CGRectGetMidY(r));
            if (i == _movingMark.row && dy < 3) d -= 4;
        }
        if (d < distance) { distance = d; best = i; }
    }
    if (best == NSNotFound) return (SSMark){NSNotFound,0};
    SS17ScanLine *line = _rows[best];
    CGRect r = [self lineRect:best];
    CGFloat x = (point.x-r.origin.x)/r.size.width;
    return (SSMark){best,SSGlyphAt(line.boundaries.bytes,line.count,x)};
}
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if (![super pointInside:point withEvent:event]) return NO;
    if (_active || _tracking) return YES;
    SSMark mark = [self markAt:point dragging:NO];
    return mark.row != NSNotFound;
}
- (void)paintSelection {
    [[UIColor.systemBlueColor colorWithAlphaComponent:.29] setFill];
    for (NSUInteger i=_span.start.row; i<=_span.end.row; i++) {
        CGRect r = [self selectedRect:i];
        [[UIBezierPath bezierPathWithRoundedRect:r cornerRadius:2] fill];
    }
    [UIColor.systemBlueColor setFill];
    for (int i=0; i<2; i++) {
        CGPoint p = [self knob:i==0];
        CGRect r = [self selectedRect:i==0 ? _span.start.row : _span.end.row];
        UIRectFill(CGRectMake(p.x-1,CGRectGetMinY(r)-(i==0 ? 4 : 0),2,r.size.height+4));
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(p.x-4.5,p.y-4.5,9,9)] fill];
    }
}
- (void)drawRect:(CGRect)rect {
    if (!_active) return;
    [self paintSelection];
    if (!_moving || !_page) return;
    CGFloat radius = 43;
    CGFloat x = SSBound(_finger.x,radius+5,self.bounds.size.width-radius-5);
    CGFloat y = _finger.y-84;
    if (y < self.safeAreaInsets.top+radius) y = _finger.y+84;
    y = SSBound(y,self.safeAreaInsets.top+radius+2,CGRectGetHeight(self.bounds)-self.safeAreaInsets.bottom-radius-4);
    UIBezierPath *circle = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(x-radius,y-radius,2*radius,2*radius)];
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSaveGState(context);
    CGContextSetShadowWithColor(context,CGSizeMake(0,3),8,[UIColor.blackColor colorWithAlphaComponent:.32].CGColor);
    [UIColor.systemBackgroundColor setFill]; [circle fill];
    CGContextRestoreGState(context);
    CGContextSaveGState(context); [circle addClip];
    CGContextTranslateCTM(context,x,y); CGContextScaleCTM(context,1.8,1.8);
    CGContextTranslateCTM(context,-_finger.x,-_finger.y);
    // Magnify only the same frozen, approved frame. Never resnapshot the host.
    [_page drawInRect:self.bounds]; [self paintSelection];
    CGContextRestoreGState(context);
    [UIColor.systemBackgroundColor setStroke]; circle.lineWidth = 2; [circle stroke];
}
- (void)updateAt:(CGPoint)point {
    point.x += _fineOffset.x; point.y += _fineOffset.y;
    SSMark mark = [self markAt:point dragging:YES];
    if (mark.row == NSNotFound) return;
    _finger = point;
    if (!SSMarkEqual(mark,_movingMark)) {
        CFTimeInterval now = CACurrentMediaTime();
        if (_feedback && now-_lastTick >= .045) {
            [_feedback selectionChanged]; [_feedback prepare]; _lastTick = now;
        }
    }
    _movingMark = mark;
    _span = SSBetween(_anchor,mark);
    [self setNeedsDisplay];
}
- (void)beginAdjusting {
    _active = _moving = YES;
    self.edgeAccessory.alpha = 0;
    [_menu removeFromSuperview]; _menu = nil;
    NSDictionary *settings = SSOptions();
    if (![settings[@"silent"] boolValue] && [settings[@"dragHaptic"] boolValue]) {
        _feedback = [UISelectionFeedbackGenerator new]; [_feedback prepare];
    }
    [self updateAt:_start];
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (_tracking) return;
    if (self.selectionInterrupted) self.selectionInterrupted();
    _start = [touches.anyObject locationInView:self];
    _previousActive = _active; _previous = _span;
    NSInteger handle = [self handleAt:_start];
    _handleDrag = handle != 0;
    _fineOffset = CGPointZero;
    _tracking = YES; _moving = NO;
    if (handle) {
        _anchor = handle < 0 ? _span.end : _span.start;
        _movingMark = handle < 0 ? _span.start : _span.end;
        const SSGlyphStop *stops = _rows[_movingMark.row].boundaries.bytes;
        CGFloat local = (stops[_movingMark.glyph].x+stops[_movingMark.glyph+1].x)*.5;
        CGRect line = [self lineRect:_movingMark.row];
        _fineOffset = CGPointMake(CGRectGetMinX(line)+line.size.width*local-_start.x,CGRectGetMidY(line)-_start.y);
        _startedOnLine = YES;
    } else {
        _anchor = [self markAt:_start dragging:NO];
        _movingMark = _anchor;
        _startedOnLine = _anchor.row != NSNotFound;
    }
    if (!_startedOnLine) return;
    NSUInteger ticket = ++_pressTicket;
    __weak typeof(self) weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,300*NSEC_PER_MSEC),dispatch_get_main_queue(), ^{
        SS17ScanSelection *view = weak;
        if (view && view.window && view->_tracking && !view->_moving && view->_pressTicket == ticket) [view beginAdjusting];
    });
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!_tracking || !_startedOnLine) return;
    CGPoint p = [touches.anyObject locationInView:self];
    if (!_moving && hypot(p.x-_start.x,p.y-_start.y) >= 4) [self beginAdjusting];
    if (_moving) [self updateAt:p];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!_tracking) return;
    _tracking = NO; _pressTicket++;
    if (!_startedOnLine) { [self clearSelection]; return; }
    CGPoint end = [touches.anyObject locationInView:self];
    BOOL moved = hypot(end.x-_start.x,end.y-_start.y) >= 4;
    if (!_moving && moved) [self beginAdjusting];
    BOOL plainTap = !_moving && !_handleDrag;
    if (_moving) [self updateAt:end];
    else if (!_handleDrag) {
        NSUInteger i = _anchor.row;
        _span = SSBetween((SSMark){i,0},(SSMark){i,_rows[i].count-1});
    }
    _feedback = nil; _active = YES; _moving = NO;
    [self setNeedsDisplay]; [self showMenu];
    if (moved && self.dragCommitted) {
        self.dragCommitted(self.selectedText);
        return;
    }
    if (plainTap && _allowsTranslation && self.selectionSettled) self.selectionSettled(self.selectedText);
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!_tracking) return;
    [self clearSelection];
    if (_previousActive) { _span = _previous; _active = YES; [self setNeedsDisplay]; [self showMenu]; }
}
- (void)interruptPendingTranslation {
    if (self.selectionInterrupted) self.selectionInterrupted();
}
- (void)invoke:(UIButton *)button {
    if (!_active || _tracking || !self.window || self.hidden) return;
    if (self.selectionInterrupted) self.selectionInterrupted();
    SS17TextCommand action = (SS17TextCommand)button.tag;
    if (action == SS17TextAll) {
        _span = SSBetween((SSMark){0,0},(SSMark){_rows.count-1,_rows.lastObject.count-1});
        [self setNeedsDisplay]; [self setNeedsLayout];
        return;
    }
    NSString *text = self.selectedText;
    if (text.length && self.onCommand) self.onCommand(action,text,button);
}
- (void)translateSileoSelection:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan || !_active || _tracking || !self.window || self.hidden) return;
    if (self.selectionInterrupted) self.selectionInterrupted();
    NSString *text=self.selectedText;
    if (text.length && self.onCommand) self.onCommand(SS17TextSileoTranslate,text,(UIButton *)gesture.view);
}
- (void)showMenu {
    [_menu removeFromSuperview];
    self.edgeAccessory.alpha = 0;
    _menu = [UIView new];
    SS17GlassBackdrop(_menu,13);
    UIView *buttons = [UIView new];
    [_menu addSubview:buttons];
    _menuButtons = buttons;
    _menu.layer.cornerRadius = 13; _menu.layer.cornerCurve = kCACornerCurveContinuous;
    _menu.layer.shadowRadius = 6; _menu.layer.shadowOpacity = .09; _menu.layer.shadowOffset = CGSizeMake(0,2);
    NSArray *titles = @[@"复制",@"全选",@"翻译",@"百科",@"分享打开",@"AI"];
    NSArray *actions = @[@(SS17TextCopy),@(SS17TextAI),@(SS17TextAll),@(SS17TextTranslate),@(SS17TextEncyclopedia),@(SS17TextWeb)];
    for (NSNumber *key in actions) {
        NSInteger action = key.integerValue;
        if (action == SS17TextTranslate && !_allowsTranslation) continue;
        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        button.tag = action; button.tintColor = UIColor.labelColor;
        button.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
        button.titleLabel.minimumScaleFactor = .68; button.titleLabel.adjustsFontSizeToFitWidth = YES;
        button.accessibilityLabel = titles[action];
        [button setTitle:titles[action] forState:UIControlStateNormal];
        if (action == SS17TextWeb) button.accessibilityHint = @"识别选中内容并打开系统分享面板";
        [button addTarget:self action:@selector(interruptPendingTranslation) forControlEvents:UIControlEventTouchDown];
        [button addTarget:self action:@selector(invoke:) forControlEvents:UIControlEventTouchUpInside];
        if (action == SS17TextAI && [NSBundle.mainBundle.bundleIdentifier.lowercaseString containsString:@"sileo"]) {
            [button addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(translateSileoSelection:)]];
            button.accessibilityHint=@"长按翻译选中的软件包介绍";
        }
        if (_menuButtons.subviews.count) {
            UIView *divider = [UIView new]; divider.tag = 750;
            divider.userInteractionEnabled = NO; divider.backgroundColor = UIColor.separatorColor;
            [button addSubview:divider];
        }
        [_menuButtons addSubview:button];
    }
    [self addSubview:_menu]; [self setNeedsLayout];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    if (!_active || !_menu) return;
    UIEdgeInsets insets = self.safeAreaInsets;
    CGFloat left = insets.left+8, right = self.bounds.size.width-insets.right-8;
    CGFloat top = insets.top+6, bottom = self.bounds.size.height-insets.bottom-58;
    CGRect first = [self selectedRect:_span.start.row], last = [self selectedRect:_span.end.row];
    NSUInteger n = _menuButtons.subviews.count;
    CGFloat w = MIN(MAX(1,right-left),n*50+40);
    CGFloat h = 44;
    CGFloat cx = CGRectGetMidX(CGRectUnion(first,last));
    CGFloat y = SSMenuY(CGRectGetMinY(first),CGRectGetMaxY(last),h,top,bottom);
    _menu.frame = CGRectMake(SSBound(cx-w*.5,left,right-w),y,w,h);
    _menuButtons.frame = _menu.bounds;
    CGFloat x = 0, unit = w/(n + 0.8);
    for (NSUInteger i=0; i<n; i++) {
        UIView *button = _menuButtons.subviews[i];
        CGFloat width = button.tag == SS17TextWeb ? unit*1.8 : unit;
        button.frame = CGRectMake(x,0,width,h);
        CGFloat pixel = 1.0/MAX(1,self.traitCollection.displayScale);
        [button viewWithTag:750].frame = CGRectMake(0,14,pixel,h-28);
        x += width;
    }
}
@end
