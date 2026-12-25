// FFPanel.m — panel de precisión, mira y aim assist por toques para Free Fire (iOS, sin jailbreak)
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <mach/mach_time.h>

#define kVer @"1.0"

static NSUserDefaults *D(void) { return NSUserDefaults.standardUserDefaults; }

#pragma mark - Toques HID
typedef struct __IOHIDEvent *IOHIDEventRef;
#define kHIDDigitizer 11
#define kHIDDisplayIntegrated (kHIDDigitizer << 16)

extern IOHIDEventRef IOHIDEventCreateDigitizerEvent(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t, float, float, float, float, float, Boolean, Boolean, uint32_t);
extern IOHIDEventRef IOHIDEventCreateDigitizerFingerEvent(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t, float, float, float, float, float, Boolean, Boolean, uint32_t);
extern void IOHIDEventAppendEvent(IOHIDEventRef, IOHIDEventRef, uint32_t);
extern void IOHIDEventSetIntegerValue(IOHIDEventRef, uint32_t, CFIndex);

@interface UIEvent (FFHID)
+ (UIEvent *)eventWithIOHIDEvent:(IOHIDEventRef)e;
@end

static void FFSend(IOHIDEventRef hand) {
    UIEvent *ev = [UIEvent eventWithIOHIDEvent:hand];
    [[UIApplication sharedApplication] sendEvent:ev];
    CFRelease(hand);
}

static IOHIDEventRef FFMakeTouch(uint32_t f, CGPoint p, BOOL down) {
    CGFloat s = [D() boolForKey:@"hidScale"] ? UIScreen.mainScreen.scale : 1.0;
    float x = p.x * s, y = p.y * s;
    IOHIDEventRef finger = IOHIDEventCreateDigitizerFingerEvent(
        kCFAllocatorDefault, mach_absolute_time(), f, f + 1, 2, x, y, 0, 1, 0, down, down, 0);
    IOHIDEventRef hand = IOHIDEventCreateDigitizerEvent(
        kCFAllocatorDefault, mach_absolute_time(), 3, 0, 1, 0, 0, x, y, 0, 1, 0, true, true, 0);
    IOHIDEventAppendEvent(hand, finger, 0);
    IOHIDEventSetIntegerValue(hand, kHIDDisplayIntegrated, 1);
    CFRelease(finger);
    return hand;
}

static void FFHold(CGPoint p, BOOL down, uint32_t f) { FFSend(FFMakeTouch(f, p, down)); }

static void FFAt(double ms, void (^b)(void)) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(ms * NSEC_PER_MSEC)),
                   dispatch_get_main_queue(), b);
}

static double FFJ(double v, double pct) {
    return v + ((double)arc4random_uniform(2000) / 1000.0 - 1.0) * (v * pct);
}

static UIColor *FFColor(NSInteger rgb, double a) {
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0
                           green:((rgb >> 8) & 0xFF) / 255.0
                            blue:(rgb & 0xFF) / 255.0 alpha:a];
}

#pragma mark - Cruz
@interface FFCrosshair : UIView @end
@implementation FFCrosshair
- (instancetype)init {
    if (self = [super initWithFrame:CGRectMake(0, 0, 200, 200)]) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = UIColor.clearColor;
        self.opaque = NO;
    }
    return self;
}
- (void)drawRect:(CGRect)r {
    CGFloat size = [D() doubleForKey:@"chSize"], gap = [D() doubleForKey:@"chGap"];
    CGFloat th = MAX(1.0, [D() doubleForKey:@"chThick"]);
    UIColor *c = FFColor([D() integerForKey:@"chColor"], [D() doubleForKey:@"chOpacity"]);
    CGFloat cx = CGRectGetMidX(r), cy = CGRectGetMidY(r);
    [c setStroke]; [c setFill];
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(cx - gap - size, cy)]; [p addLineToPoint:CGPointMake(cx - gap, cy)];
    [p moveToPoint:CGPointMake(cx + gap, cy)];        [p addLineToPoint:CGPointMake(cx + gap + size, cy)];
    [p moveToPoint:CGPointMake(cx, cy - gap - size)]; [p addLineToPoint:CGPointMake(cx, cy - gap)];
    [p moveToPoint:CGPointMake(cx, cy + gap)];        [p addLineToPoint:CGPointMake(cx, cy + gap + size)];
    p.lineWidth = th; p.lineCapStyle = kCGLineCapRound;
    [p stroke];
    if ([D() boolForKey:@"chDot"])
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(cx - th, cy - th, th * 2, th * 2)] fill];
}
@end

#pragma mark - Ventana passthrough
@interface FFWindow : UIWindow @end
@implementation FFWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *v = [super hitTest:point withEvent:event];
    return (v == self.rootViewController.view) ? nil : v;
}
@end

#pragma mark - Overlay
@interface FFOverlay : NSObject
@property (nonatomic, strong) FFWindow *win;
@property (nonatomic, strong) FFCrosshair *cross;
@property (nonatomic, strong) UIView *panel, *ball, *box;
@property (nonatomic, strong) UILabel *fps;
@property (nonatomic, strong) CADisplayLink *link;
@property (nonatomic) NSInteger testPreset;
@property (nonatomic) BOOL compact;
+ (instancetype)shared;
- (void)boot;
- (void)reshow;
@end

static BOOL gBusy = NO;
static uint32_t gF1, gF2;

#pragma mark - Motor de aim assist
static void FFAimShot(int preset) {
    if (gBusy) return;
    gBusy = YES;

    CGRect b = FFOverlay.shared.win.bounds;
    CGPoint fire = CGPointMake(b.size.width  * [D() doubleForKey:@"orgX"] / 100.0,
                               b.size.height * [D() doubleForKey:@"orgY"] / 100.0);
    CGPoint c    = CGPointMake(CGRectGetMidX(b) + FFJ(0, 9), CGRectGetMidY(b));

    NSString *pk = [NSString stringWithFormat:@"p%d", preset];
    CGFloat dist   = FFJ([D() doubleForKey:[pk stringByAppendingString:@"Dist"]], 0.07);
    double  dur    = MAX(0.05, FFJ([D() doubleForKey:[pk stringByAppendingString:@"Ms"]], 0.12) / 1000.0);
    double  k      = MAX(1.2, [D() doubleForKey:@"curve"]);
    double  burst  = MAX(140, [D() doubleForKey:@"burstMs"]);
    CGFloat recoil = [D() doubleForKey:@"recoilPx"];

    gF1 = 1000 + arc4random_uniform(4000);
    gF2 = gF1 + 5000;

    FFHold(fire, YES, gF1);
    FFAt(30, ^{
        FFHold(c, YES, gF2);
        int steps = MAX(10, (int)(dur * 120));
        for (int i = 1; i <= steps; i++) {
            double t = (double)i / steps;
            double e = 1.0 - pow(1.0 - t, k);
            CGPoint p = CGPointMake(c.x + FFJ(0, 3), c.y - dist * e);
            FFAt(30 + t * dur * 1000.0, ^{ FFHold(p, YES, gF2); });
        }
        FFAt(30 + dur * 1000.0, ^{
            CGPoint base = CGPointMake(c.x, c.y - dist);
            int n = recoil > 0 ? (int)(burst / 55.0) : 0;
            for (int i = 1; i <= n; i++) {
                int j = i;
                FFAt(j * 55.0, ^{ FFHold(CGPointMake(base.x + FFJ(0, 2), base.y + recoil * j), YES, gF2); });
            }
            FFAt(MAX(burst, n * 55.0 + 60), ^{
                FFHold(CGPointMake(base.x, base.y + recoil * n), NO, gF2);
                gBusy = NO;
            });
        });
    });
    FFAt(burst, ^{ FFHold(fire, NO, gF1); });
}

@implementation FFOverlay

+ (instancetype)shared {
    static FFOverlay *s; static dispatch_once_t o;
    dispatch_once(&o, ^{ s = [FFOverlay new]; });
    return s;
}

- (void)boot {
    UIWindowScene *sc = (UIWindowScene *)UIApplication.sharedApplication.connectedScenes.allObjects.firstObject;
    if (!sc) { FFAt(600, ^{ [self boot]; }); return; }

    self.win = [[FFWindow alloc] initWithWindowScene:sc];
    self.win.frame = sc.coordinateSpace.bounds;
    self.win.windowLevel = UIWindowLevelAlert + 100;
    self.win.backgroundColor = UIColor.clearColor;
    self.win.rootViewController = [UIViewController new];
    self.win.hidden = NO;

    self.cross = [FFCrosshair new];
    self.cross.center = CGPointMake(CGRectGetMidX(self.win.bounds), CGRectGetMidY(self.win.bounds));
    [self.win.rootViewController.view addSubview:self.cross];
    self.cross.hidden = ![D() boolForKey:@"chOn"];

    [self buildBall];
    [self buildTriggers];
    [self buildPanel];

    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(reshow)
        name:UIApplicationDidBecomeActiveNotification object:nil];
}

- (void)reshow { self.win.hidden = NO; }

#pragma mark UI
- (void)buildBall {
    self.ball = [[UIView alloc] initWithFrame:CGRectMake(30, 80, 52, 52)];
    self.ball.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
    self.ball.layer.cornerRadius = 26;
    self.ball.layer.borderWidth = 1.5;
    self.ball.layer.borderColor = FFColor(0x00E676, 1).CGColor;
    UILabel *l = [[UILabel alloc] initWithFrame:self.ball.bounds];
    l.text = @"FF"; l.textColor = UIColor.whiteColor;
    l.font = [UIFont boldSystemFontOfSize:15]; l.textAlignment = NSTextAlignmentCenter;
    [self.ball addSubview:l];
    [self.win.rootViewController.view addSubview:self.ball];

    [self.ball addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(togglePanel)]];
    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(toggleCompact)];
    lp.minimumPressDuration = 0.5;
    [self.ball addGestureRecognizer:lp];
    [self.ball addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragBall:)]];
}

- (void)dragBall:(UIPanGestureRecognizer *)g {
    CGPoint t = [g translationInView:self.win];
    self.ball.center = CGPointMake(self.ball.center.x + t.x, self.ball.center.y + t.y);
    [g setTranslation:CGPointZero inView:self.win];
}

- (void)togglePanel { self.panel.hidden = !self.panel.hidden; }

- (void)toggleCompact {
    self.compact = !self.compact;
    self.box.hidden = self.compact;
    self.panel.hidden = YES;
    self.ball.transform = self.compact ? CGAffineTransformMakeScale(0.55, 0.55) : CGAffineTransformIdentity;
    self.ball.alpha = self.compact ? 0.35 : 1.0;
}

- (void)buildTriggers {
    self.box = [[UIView alloc] initWithFrame:CGRectMake(30, 145, 52, 132)];
    [self.win.rootViewController.view addSubview:self.box];
    for (int i = 1; i <= 3; i++) {
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
        btn.frame = CGRectMake(0, (i - 1) * 44, 52, 38);
        btn.tag = i;
        [btn setTitle:[NSString stringWithFormat:@"%d", i] forState:UIControlStateNormal];
        btn.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
        btn.layer.cornerRadius = 12;
        btn.layer.borderWidth = 1;
        btn.layer.borderColor = FFColor(0x00E676, 0.9).CGColor;
        [btn setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        [btn addAction:[UIAction actionWithHandler:^(UIAction *a) {
            FFAimShot((int)((UIButton *)a.sender).tag);
        }] forControlEvents:UIControlEventTouchUpInside];
        [self.box addSubview:btn];
    }
    [self.box addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragBox:)]];
}

- (void)dragBox:(UIPanGestureRecognizer *)g {
    CGPoint t = [g translationInView:self.win];
    self.box.center = CGPointMake(self.box.center.x + t.x, self.box.center.y + t.y);
    [g setTranslation:CGPointZero inView:self.win];
}

- (UILabel *)label:(NSString *)t color:(UIColor *)c size:(CGFloat)s bold:(BOOL)b {
    UILabel *l = [UILabel new];
    l.text = t; l.textColor = c; l.font = [UIFont systemFontOfSize:s weight:b ? UIFontWeightBold : UIFontWeightRegular];
    return l;
}

- (void)row:(UIStackView *)st title:(NSString *)t key:(NSString *)k min:(double)mn max:(double)mx fmt:(NSString *)fmt {
    UILabel *tl = [self label:t color:[UIColor colorWithWhite:0.85 alpha:1] size:11 bold:NO];
    UILabel *vl = [self label:@"" color:FFColor(0x00E676, 1) size:11 bold:YES];
    vl.textAlignment = NSTextAlignmentRight;
    UISlider *s = [UISlider new];
    s.minimumValue = mn; s.maximumValue = mx;
    s.value = [D() doubleForKey:k];
    vl.text = [NSString stringWithFormat:fmt, s.value];
    [s addAction:[UIAction actionWithHandler:^(UIAction *a) {
        UISlider *sl = (UISlider *)a.sender;
        [D() setDouble:sl.value forKey:k];
        vl.text = [NSString stringWithFormat:fmt, sl.value];
        [self.cross setNeedsDisplay];
    }] forControlEvents:UIControlEventValueChanged];
    UIStackView *h = [[UIStackView alloc] initWithArrangedSubviews:@[tl, vl]];
    h.distribution = UIStackViewDistributionFillEqually;
    [st addArrangedSubview:h];
    [st addArrangedSubview:s];
}

- (void)switchRow:(UIStackView *)st title:(NSString *)t key:(NSString *)k action:(void (^)(BOOL on))act {
    UILabel *l = [self label:t color:UIColor.whiteColor size:12 bold:NO];
    UISwitch *sw = [UISwitch new];
    sw.on = [D() boolForKey:k];
    [sw addAction:[UIAction actionWithHandler:^(UIAction *a) {
        BOOL on = ((UISwitch *)a.sender).on;
        [D() setBool:on forKey:k];
        if (act) act(on);
    }] forControlEvents:UIControlEventValueChanged];
    UIStackView *h = [[UIStackView alloc] initWithArrangedSubviews:@[l, sw]];
    h.distribution = UIStackViewDistributionEqualSpacing;
    [st addArrangedSubview:h];
}

- (void)buildPanel {
    CGRect f = self.win.bounds;
    CGFloat w = 270, h = MIN(470, f.size.height - 90);
    self.panel = [[UIView alloc] initWithFrame:CGRectMake(f.size.width - w - 16, 55, w, h)];
    self.panel.backgroundColor = [UIColor colorWithWhite:0.05 alpha:0.94];
    self.panel.layer.cornerRadius = 16;
    self.panel.layer.borderWidth = 1;
    self.panel.layer.borderColor = FFColor(0x00E676, 0.6).CGColor;
    self.panel.hidden = YES;
    [self.win.rootViewController.view addSubview:self.panel];

    UIScrollView *sv = [[UIScrollView alloc] initWithFrame:CGRectInset(self.panel.bounds, 12, 12)];
    [self.panel addSubview:sv];
    UIStackView *st = [[UIStackView alloc] initWithFrame:CGRectMake(0, 0, w - 24, 0)];
    st.axis = UILayoutConstraintAxisVertical; st.spacing = 5;
    [sv addSubview:st];

    [st addArrangedSubview:[self label:[NSString stringWithFormat:@"FF PANEL %@  ·  PRECISION", kVer]
                                 color:FFColor(0x00E676, 1) size:13 bold:YES]];

    [self switchRow:st title:@"Mira activa" key:@"chOn" action:^(BOOL on){ self.cross.hidden = !on; }];
    [self row:st title:@"Longitud" key:@"chSize" min:4 max:40 fmt:@"%.0f"];
    [self row:st title:@"Grosor" key:@"chThick" min:1 max:6 fmt:@"%.0f"];
    [self row:st title:@"Hueco" key:@"chGap" min:0 max:24 fmt:@"%.0f"];
    [self row:st title:@"Opacidad" key:@"chOpacity" min:0.2 max:1 fmt:@"%.2f"];

    [st addArrangedSubview:[self label:@"ORIGEN DEL BOTON DE DISPARO" color:FFColor(0x00E676, 1) size:10 bold:YES]];
    [self row:st title:@"Origen X (%)" key:@"orgX" min:0 max:100 fmt:@"%.0f"];
    [self row:st title:@"Origen Y (%)" key:@"orgY" min:0 max:100 fmt:@"%.0f"];
    [self switchRow:st title:@"Toques en pixeles" key:@"hidScale" action:nil];

    [st addArrangedSubview:[self label:@"PUNTERIA" color:FFColor(0x00E676, 1) size:10 bold:YES]];
    [self row:st title:@"Curva" key:@"curve" min:1.2 max:3.0 fmt:@"%.2f"];
    [self row:st title:@"Rafaga (ms)" key:@"burstMs" min:140 max:900 fmt:@"%.0f"];
    [self row:st title:@"Anti-retroceso" key:@"recoilPx" min:0 max:4 fmt:@"%.1f"];
    for (int i = 1; i <= 3; i++) {
        NSString *p = [NSString stringWithFormat:@"p%d", i];
        [self row:st title:[NSString stringWithFormat:@"P%d distancia", i] key:[p stringByAppendingString:@"Dist"] min:0 max:400 fmt:@"%.0f"];
        [self row:st title:[NSString stringWithFormat:@"P%d duracion", i] key:[p stringByAppendingString:@"Ms"] min:60 max:400 fmt:@"%.0f"];
    }

    UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:@[@"1", @"2", @"3"]];
    seg.selectedSegmentIndex = 1;
    self.testPreset = 2;
    [seg addAction:[UIAction actionWithHandler:^(UIAction *a) {
        self.testPreset = ((UISegmentedControl *)a.sender).selectedSegmentIndex + 1;
    }] forControlEvents:UIControlEventValueChanged];
    [st addArrangedSubview:seg];

    UIButton *test = [UIButton buttonWithType:UIButtonTypeSystem];
    [test setTitle:@"Probar disparo del preset" forState:UIControlStateNormal];
    [test addAction:[UIAction actionWithHandler:^(UIAction *a){ FFAimShot((int)self.testPreset); }]
        forControlEvents:UIControlEventTouchUpInside];
    [st addArrangedSubview:test];

    UIButton *probe = [UIButton buttonWithType:UIButtonTypeSystem];
    [probe setTitle:@"Probar toque en el origen" forState:UIControlStateNormal];
    [probe addAction:[UIAction actionWithHandler:^(UIAction *a){
        CGRect b = self.win.bounds;
        CGPoint o = CGPointMake(b.size.width * [D() doubleForKey:@"orgX"] / 100.0,
                                b.size.height * [D() doubleForKey:@"orgY"] / 100.0);
        uint32_t f = 1000 + arc4random_uniform(4000);
        FFHold(o, YES, f);
        FFAt(90, ^{ FFHold(o, NO, f); });
    }] forControlEvents:UIControlEventTouchUpInside];
    [st addArrangedSubview:probe];

    self.fps = [self label:@"-- fps" color:FFColor(0x00E676, 1) size:12 bold:YES];
    self.fps.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightMedium];
    [st addArrangedSubview:self.fps];

    [st sizeToFit];
    sv.contentSize = st.frame.size;

    self.link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
    [self.link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

- (void)tick:(CADisplayLink *)l { self.fps.text = [NSString stringWithFormat:@"%.0f fps", 1.0 / l.duration]; }

@end

__attribute__((constructor)) static void ff_init(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [D() registerDefaults:@{
            @"chOn": @YES, @"chSize": @14, @"chThick": @2, @"chGap": @5,
            @"chOpacity": @0.9, @"chDot": @YES, @"chColor": @0x00FF66,
            @"orgX": @82, @"orgY": @74, @"hidScale": @NO,
            @"curve": @2.2, @"burstMs": @420, @"recoilPx": @1.5,
            @"p1Dist": @90, @"p1Ms": @150,
            @"p2Dist": @150, @"p2Ms": @200,
            @"p3Dist": @240, @"p3Ms": @280}];
        [FFOverlay.shared boot];
    });
}
