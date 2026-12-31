// A single contour keeps the arrow and panel background identical.
static void dismissPanel(void);
@interface IpiPanel : NSPanel @end
@implementation IpiPanel
- (BOOL)canBecomeKeyWindow { return YES; }
- (void)cancelOperation:(id)sender { dismissPanel(); }
@end
@interface Bubble : NSView
@property CGFloat tip;
@end
@implementation Bubble
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirty {
    CGFloat w=self.bounds.size.width-0.5,h=self.bounds.size.height-0.5;
    CGFloat t=11,x=self.tip,r=20,k=r*0.45;
    NSBezierPath *path=[NSBezierPath bezierPath];
    [path moveToPoint:NSMakePoint(r,t)];
    [path lineToPoint:NSMakePoint(x-13,t)];
    [path curveToPoint:NSMakePoint(x,1) controlPoint1:NSMakePoint(x-7,t) controlPoint2:NSMakePoint(x-3,1)];
    [path curveToPoint:NSMakePoint(x+13,t) controlPoint1:NSMakePoint(x+3,1) controlPoint2:NSMakePoint(x+7,t)];
    [path lineToPoint:NSMakePoint(w-r,t)];
    [path curveToPoint:NSMakePoint(w,t+r) controlPoint1:NSMakePoint(w-k,t) controlPoint2:NSMakePoint(w,t+k)];
    [path lineToPoint:NSMakePoint(w,h-r)];
    [path curveToPoint:NSMakePoint(w-r,h) controlPoint1:NSMakePoint(w,h-k) controlPoint2:NSMakePoint(w-k,h)];
    [path lineToPoint:NSMakePoint(r,h)];
    [path curveToPoint:NSMakePoint(.5,h-r) controlPoint1:NSMakePoint(k,h) controlPoint2:NSMakePoint(.5,h-k)];
    [path lineToPoint:NSMakePoint(.5,t+r)];
    [path curveToPoint:NSMakePoint(r,t) controlPoint1:NSMakePoint(.5,t+k) controlPoint2:NSMakePoint(k,t)];
    [path closePath];
    [[NSColor colorWithSRGBRed:27/255. green:30/255. blue:32/255. alpha:1] setFill];[path fill];
    [[NSColor colorWithWhite:0 alpha:.6] setStroke];path.lineWidth=1;[path stroke];
}
@end
static Bubble *bubble;
static id outsideClicks;
static NSRect anchoredFrame(NSRect button,NSRect screen,NSSize content,CGFloat *tip){
    CGFloat cx=NSMidX(button), h=content.height+11;
    CGFloat left=round(MIN(MAX(cx-content.width/2,NSMinX(screen)+4),NSMaxX(screen)-content.width-4));
    *tip=MAX(34,MIN(content.width-34,cx-left));
    return NSMakeRect(left,NSMinY(button)-h,content.width,h);
}
static void alignPanel(void){
    NSStatusBarButton *b=item.button;
    if(!b.window.screen || !bubble)return;
    NSRect button=[b.window convertRectToScreen:[b convertRect:b.bounds toView:nil]];
    CGFloat tip;
    NSRect target=anchoredFrame(button,b.window.screen.frame,root.frame.size,&tip);
    if(!NSEqualRects(target,pop.frame))[pop setFrame:target display:NO];
    root.frame=NSMakeRect(0,11,target.size.width,target.size.height-11);
    if(bubble.tip!=tip){bubble.tip=tip;bubble.needsDisplay=YES;}
    [pop invalidateShadow];
}
static void alignIfOpen(void){if(pop.visible)alignPanel();}
static void initPanel(void){
    pop=[[IpiPanel alloc] initWithContentRect:NSMakeRect(0,0,312,397)
        styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    pop.opaque=NO;pop.backgroundColor=NSColor.clearColor;pop.hasShadow=YES;
    pop.level=NSPopUpMenuWindowLevel;pop.hidesOnDeactivate=NO;pop.releasedWhenClosed=NO;
    pop.collectionBehavior=NSWindowCollectionBehaviorMoveToActiveSpace|NSWindowCollectionBehaviorFullScreenAuxiliary;
    pop.appearance=[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    bubble=[[Bubble alloc]initWithFrame:NSMakeRect(0,0,312,397)];
    bubble.tip=156;pop.contentView=bubble;
    NSNotificationCenter *nc=NSNotificationCenter.defaultCenter;
    for(NSString *n in @[NSWindowDidMoveNotification,NSWindowDidResizeNotification])
        [nc addObserverForName:n object:item.button.window queue:nil usingBlock:^(NSNotification *note){
            if(note.object==item.button.window)alignIfOpen();
        }];
    item.button.postsFrameChangedNotifications=YES;
    [nc addObserverForName:NSViewFrameDidChangeNotification object:item.button queue:nil usingBlock:^(NSNotification *note){alignIfOpen();}];
    [nc addObserverForName:NSApplicationDidChangeScreenParametersNotification object:nil queue:nil usingBlock:^(NSNotification *note){alignIfOpen();}];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceActiveSpaceDidChangeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note){if(pop.visible)dismissPanel();}];
}
static void dismissPanel(void){
    [timer invalidate];timer=nil;
    if(outsideClicks){[NSEvent removeMonitor:outsideClicks];outsideClicks=nil;}
    [item.button highlight:NO];
    [pop orderOut:nil];
}
static void presentPanel(void){
    alignPanel();
    [pop makeKeyAndOrderFront:nil];
    [item.button highlight:YES];
    if(!outsideClicks)outsideClicks=[NSEvent addGlobalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown|NSEventMaskRightMouseDown|NSEventMaskOtherMouseDown handler:^(NSEvent *event){
        dismissPanel();
    }];
}
