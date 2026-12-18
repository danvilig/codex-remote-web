// Included only by the disposable native CI driver, never the installed app.
#import <sys/sysctl.h>
#import "LoadedWebKit.h"

@interface CRW36Indicator : NSView
@property BOOL painted;
@end
@implementation CRW36Indicator
- (NSView *)hitTest:(NSPoint)point { (void)point; return nil; }
- (void)drawRect:(NSRect)area {
    [[NSColor clearColor] setFill];
    NSRectFillUsingOperation(area, NSCompositingOperationCopy);
    if (!self.painted) return;
    NSRect bounds = self.bounds;
    NSRect a, b;
    NSDivideRect(bounds, &a, &b, NSWidth(bounds)/2.0, NSMinXEdge);
    [[NSColor colorWithSRGBRed:1 green:0 blue:1 alpha:1] setFill];
    NSRectFill(a);
    [[NSColor colorWithSRGBRed:0 green:1 blue:1 alpha:1] setFill];
    NSRectFill(b);
}
@end
static NSTitlebarAccessoryViewController *crw36Accessory;
static __weak NSWindow *crw36Window;
static NSInteger crw36State;

static BOOL crw36Allowed(void) {
    NSDictionary *e = NSProcessInfo.processInfo.environment;
    char build[32] = {0}; size_t len = sizeof build;
    return [e[@"CRW36_LOCAL_DRIVER_ENABLE"] isEqual:@"installed-window-controlled"]
        && [e[@"GITHUB_ACTIONS"] isEqual:@"true"] && [e[@"RUNNER_ENVIRONMENT"] isEqual:@"github-hosted"]
        && [e[@"GITHUB_REPOSITORY"] isEqual:@"danvilig/codex-remote-web"] && [e[@"GITHUB_ACTOR"] isEqual:@"danvilig"]
        && [e[@"GITHUB_REF"] isEqual:@"refs/heads/codex/crw36-owner-stock-portable-custody"]
        && [e[@"GITHUB_JOB"] isEqual:@"installed_owner_b_only_once"] && [e[@"GITHUB_RUN_ATTEMPT"] isEqual:@"1"]
        && sysctlbyname("kern.osversion", build, &len, NULL, 0) == 0 && strcmp(build, "26A434") == 0;
}
static NSArray *crw36Rect(NSRect r) {
    return @[@(r.origin.x), @(r.origin.y), @(r.size.width), @(r.size.height)];
}
static NSRect crw36WindowROI(NSView *view, NSWindow *window) {
    NSRect screenView = [window convertRectToScreen:[view convertRect:view.bounds toView:nil]];
    return NSMakeRect(NSMinX(screenView)-NSMinX(window.frame), NSMaxY(window.frame)-NSMaxY(screenView),
                      NSWidth(screenView), NSHeight(screenView));
}
static NSDictionary *crw36Snapshot(WKWebView *web, NSWindow *window, NSString **stage) {
    // Same admission predicate. Split only the non-sensitive refusal cause.
    if (!NSApp.active || (window && (NSApp.keyWindow != window || !window.keyWindow))) {
        if (stage) *stage=@"observe_activity";
        return nil;
    }
    if (!window || web.window != window ||
        ![web.URL.absoluteString isEqual:@"crw-desktop://settings/index.html"]) {
        if (stage) *stage=@"observe_window";
        return nil;
    }
    if (!window.visible || window.miniaturized || !(window.occlusionState & NSWindowOcclusionStateVisible)
        || !window.screen || window.windowNumber <= 0) {
        if (stage) *stage=@"observe_geometry";
        return nil;
    }
    NSDictionary *webkit=crw36LoadedWebKit();
    if (!webkit) {
        if (stage) *stage=@"observe_webkit";
        return nil;
    }
    CRW36Indicator *indicator = (CRW36Indicator *)crw36Accessory.view;
    NSRect marker = indicator && indicator.window == window ? crw36WindowROI(indicator, window) : NSZeroRect;
    return @{@"window":@(window.windowNumber), @"pid":@(getpid()), @"size":@[@(NSWidth(window.frame)), @(NSHeight(window.frame))],
             @"web":crw36Rect(crw36WindowROI(web, window)), @"marker":crw36Rect(marker), @"backing":@(window.backingScaleFactor),
             @"state":@(crw36State), @"webkit":webkit};
}
static void crw36Control(NSDictionary *request) {
    NSError *refused = [NSError errorWithDomain:@"owned-fixture" code:4
                                       userInfo:@{NSLocalizedDescriptionKey:@"Owned diagnostic gate refused"}];
    if (!crw36Allowed()) { reply(request,nil,refused); return; }
    NSString *op = request[@"phase"];
    if ([op isEqual:@"restore"]) {
        NSWindow *owned = crw36Window;
        NSTitlebarAccessoryViewController *accessory = crw36Accessory;
        if (!accessory) { reply(request,@YES,nil); return; }
        if (!owned) { reply(request,nil,refused); return; }
        NSUInteger index = [owned.titlebarAccessoryViewControllers indexOfObjectIdenticalTo:accessory];
        if (accessory && index != NSNotFound) [owned removeTitlebarAccessoryViewControllerAtIndex:index];
        if (accessory && [owned.titlebarAccessoryViewControllers indexOfObjectIdenticalTo:accessory] != NSNotFound) {
            reply(request,nil,refused); return;
        }
        crw36Accessory=nil; crw36Window=nil; crw36State=0;
        reply(request,@YES,nil);
        return;
    }
    NSWindow *w=NSApp.keyWindow;
    WKWebView *web=findWebView(w.contentView);
    NSString *stateStage=nil;
    if (!crw36Snapshot(web,w,&stateStage) || (crw36Window && crw36Window != w)) {
        if (stateStage && [op isEqual:@"state"]) {
            refused=[NSError errorWithDomain:@"owned-fixture" code:4 userInfo:@{NSLocalizedDescriptionKey:stateStage}];
        }
        reply(request,nil,refused); return;
    }
    if ([op isEqual:@"snapshot"]) {
        if (crw36Window!=w || crw36State<1 || crw36State>3) { reply(request,nil,refused); return; }
        NSDictionary *before=crw36Snapshot(web,w,NULL);
        [web takeSnapshotWithConfiguration:nil completionHandler:^(NSImage *image, NSError *error) {
            NSDictionary *after=crw36Snapshot(web,w,NULL);
            if (error || !image || crw36Window!=w || ![before isEqual:after] || ![before isEqual:request[@"anchor"]]) {
                reply(request,nil,refused); return;
            }
            NSBitmapImageRep *bitmap=[NSBitmapImageRep imageRepWithData:image.TIFFRepresentation];
            NSData *png=[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
            if (!png || png.length==0 || png.length>1024*1024) { reply(request,nil,refused); return; }
            reply(request,[png base64EncodedStringWithOptions:0],nil);
        }];
        return;
    }
    // Late messages may read state but cannot mutate the accessory. The
    // parent sends a short expiry for each synchronous mutation.
    if (![op isEqual:@"state"]) {
        NSNumber *time=request[@"expires"];
        double now=NSDate.date.timeIntervalSince1970*1000.0;
        if (![time isKindOfClass:NSNumber.class] || !isfinite(time.doubleValue)
            || time.doubleValue<now || time.doubleValue-now>3500) { reply(request,nil,refused); return; }
    }
    if ([op isEqual:@"prepare"] && !crw36Accessory && crw36State==0) {
        NSTitlebarAccessoryViewController *view=[[NSTitlebarAccessoryViewController alloc] init];
        view.view=[[CRW36Indicator alloc] initWithFrame:NSMakeRect(0,0,28,14)];
        // Separate backing keeps transparent A arms from clearing the titlebar.
        view.view.wantsLayer=YES;
        view.layoutAttribute=NSLayoutAttributeRight;
        crw36Accessory=view; crw36Window=w;
        [w addTitlebarAccessoryViewController:view];
        crw36State=1;
    } else if ([op isEqual:@"show"] && crw36State==1) {
        ((CRW36Indicator *)crw36Accessory.view).painted=YES;
        [crw36Accessory.view setNeedsDisplay:YES];
        crw36State=2;
    } else if ([op isEqual:@"hide"] && crw36State==2) {
        ((CRW36Indicator *)crw36Accessory.view).painted=NO;
        [crw36Accessory.view setNeedsDisplay:YES];
        crw36State=3;
    } else if (![op isEqual:@"state"]) { reply(request,nil,refused); return; }
    NSDictionary *value=crw36Snapshot(web,w,NULL);
    reply(request,value,value?nil:refused);
}
