#import <AppKit/AppKit.h>
#import <Network/Network.h>
#import <QuartzCore/QuartzCore.h>
#include <ifaddrs.h>
#include <arpa/inet.h>

static NSStatusItem *item;
static NSPanel *pop;
static NSTextField *state,*ip,*place,*local,*latency,*feedback;
static NSView *dot;
static NSButton *copyButton;
static NSMutableArray<NSNumber *> *events,*samples;
static nw_path_monitor_t monitor;
static nw_connection_t probe;
static NSURLSession *session;

static NSTimer *timer;
static NSString *address;
static BOOL routed;
static NSUInteger notice;
static int current;
static NSString *host=@"geo.wp-statistics.com";

static void emit(int e) {
    [events addObject:@(e)];
    [NSApp postEvent:[NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint
       modifierFlags:0 timestamp:0 windowNumber:0 context:nil subtype:0 data1:0 data2:0] atStart:NO];
}
static NSColor *mint(void){return [NSColor colorWithRed:.39 green:.88 blue:.72 alpha:1];}
@interface Trace : NSView @end
static Trace *trace;
@implementation Trace
- (void)drawRect:(NSRect)rect {
    if(samples.count<2)return;
    double peak=MAX(10,[[samples valueForKeyPath:@"@max.self"] doubleValue]);
    NSBezierPath *path=[NSBezierPath bezierPath];
    for(NSUInteger i=0;i<samples.count;i++){
        NSPoint p=NSMakePoint(3+5*(16-samples.count+i),2+15*samples[i].doubleValue/peak);
        if(i)[path lineToPoint:p]; else [path moveToPoint:p];
    }
    path.lineWidth=1.6; [mint() setStroke]; [path stroke];
}
@end

static NSString *localIP(NSString *iface) {
    struct ifaddrs *list=NULL;
    NSString *result=@"—";
    if(getifaddrs(&list))return result;
    for(struct ifaddrs *a=list;a;a=a->ifa_next){
        if(!a->ifa_addr || ![iface isEqualToString:@(a->ifa_name)])continue;
        int family=a->ifa_addr->sa_family;
        char buf[INET6_ADDRSTRLEN];
        if(family==AF_INET && inet_ntop(family,&((struct sockaddr_in*)a->ifa_addr)->sin_addr,buf,sizeof buf)){
            result=@(buf); break;
        }
        if(family==AF_INET6){
            struct in6_addr *v=&((struct sockaddr_in6*)a->ifa_addr)->sin6_addr;
            if(!IN6_IS_ADDR_LINKLOCAL(v)&&inet_ntop(family,v,buf,sizeof buf))result=@(buf);
        }
    }
    freeifaddrs(list);return result;
}
#import <ServiceManagement/ServiceManagement.h>
#import <UserNotifications/UserNotifications.h>

static NSUserDefaults *defaults;
static NSView *root,*view,*mainView,*prefs;
static NSTextField *zoneLabel,*localTime,*macZone,*isp,*kind,*match,*settingsMessage;
static NSString *flag,*countryCode,*city,*zone,*previousIP,*providerIP;
static NSDate *lastCheck,*providerDate;
static NSTimer *background;
static NSInteger tab;
static BOOL testing,settingsOpen,loading,providerLoading;
static BOOL geoDelayed,stale;
static NSUInteger requestID,retries;
static NSURLSessionDataTask *geoTask,*traceTask;
static NSArray *layouts,*databases,*dbKeys,*intervals;
#include "panel.h"
static void check(void);
static void showSettings(BOOL visible);
static void schedule(void);
static void updateCheck(void);
static void loadProvider(void);

static NSString *stringValue(id s){
    return [s isKindOfClass:NSString.class] && [s length] ? s : nil;
}
static NSDictionary *dictionary(id obj){
    return [obj isKindOfClass:NSDictionary.class] ? obj : @{};
}
static NSInteger indexFor(NSString *key,NSArray *choices){
    NSInteger i=[defaults integerForKey:key];
    return i>=0 && i<choices.count?i:0;
}
static NSString *countryFlag(NSString *code){
    if(code.length!=2)return @"";
    uint32_t chars[2];
    for(int i=0;i<2;i++){
        unichar c=[code characterAtIndex:i];
        if(c<'A'||c>'Z')return @"";
        chars[i]=0x1F1E6+c-'A';
    }
    return [[NSString alloc]initWithBytes:chars length:8 encoding:NSUTF32LittleEndianStringEncoding];
}
static void clockText(void){
    NSTimeZone *tz=zone?[NSTimeZone timeZoneWithName:zone]:nil;
    NSTimeZone *here=NSTimeZone.localTimeZone;
    macZone.stringValue=here.name;
    zoneLabel.stringValue=zone?:@"—";
    if(!tz){
        localTime.stringValue=@"—";
        match.stringValue=address?@"IP estimate":@"";
        return;
    }
    NSDate *now=NSDate.date;
    NSDateFormatter *fmt=[NSDateFormatter new];
    fmt.locale=[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    fmt.timeZone=tz;fmt.dateFormat=@"HH:mm";
    NSInteger offset=[tz secondsFromGMTForDate:now]/60;
    NSString *minutes=offset%60?[NSString stringWithFormat:@":%02ld",labs(offset)%60]:@"";
    localTime.stringValue=[NSString stringWithFormat:@"%@%@ · UTC%@%ld%@",city?[city stringByAppendingString:@" · "]:@"",[fmt stringFromDate:now],offset<0?@"−":@"+",labs(offset)/60,minutes];
    localTime.toolTip=localTime.stringValue;
    match.stringValue=stale?@"Last known location":[tz.name isEqual:here.name]?@"Time zones match":@"Time zones differ";
}
static void ageText(void){
    if(stale){feedback.stringValue=@"Last known IP";return;}
    if(geoDelayed){feedback.stringValue=@"Location delayed";return;}
    if(loading){feedback.stringValue=@"Checking…";return;}
    if(current!=3){feedback.stringValue=current==4?@"Check failed":current==1?@"Offline":@"Checking…";return;}
    NSInteger secs=-[lastCheck timeIntervalSinceNow];
    feedback.stringValue=secs<10?@"Just checked":secs<60?[NSString stringWithFormat:@"%ld sec ago",secs]:[NSString stringWithFormat:@"%ld min ago",secs/60];
}
static NSColor *statusColor(void){
    return current==3?mint():current==1?NSColor.systemRedColor:NSColor.systemOrangeColor;
}
static void updateIcon(void){
    NSString *ms=latency.stringValue?:@"—";
    NSString *cc=countryCode?:@"—";
    NSString *symbol=flag.length?flag:cc;
    NSString *first=@"",*second=nil;
    if(current==4 && samples.count)first=[@"? " stringByAppendingString:ms];
    else if(current!=3)first=current==1?@"OFF":current==4?@"?":@"…";
    else switch(indexFor(@"Layout",layouts)){
        case 0:first=cc;second=ms;break;
        case 1:first=[NSString stringWithFormat:@"%@  %@",cc,ms];break;
        case 2:first=symbol;break;
        case 3:first=ms;break;
        case 4:first=[defaults boolForKey:@"NetworkInfo"] && providerIP && [providerIP isEqual:address]?isp.stringValue:@"ISP —";
               second=[NSString stringWithFormat:@"%@  %@",symbol,ms];break;
        case 5:first=[NSString stringWithFormat:@"%@ %@",symbol,ms];break;
        case 6:first=address?:@"—";break;
        case 7:first=[NSString stringWithFormat:@"%@ %@",symbol,zone?:@"—"];break;
    }
    // Draw both stacked lines at the actual menu bar height.
    BOOL show=[defaults boolForKey:@"Dot"];
    NSString *title=[second length]?[NSString stringWithFormat:@"%@, %@",first,second]:first;
    item.button.toolTip=[NSString stringWithFormat:@"Ipi · %@ · %@",state.stringValue,title];
    item.button.accessibilityLabel=item.button.toolTip;
    NSFont *font=[NSFont monospacedDigitSystemFontOfSize:second?9.5:12 weight:NSFontWeightSemibold];
    CGFloat width=ceil(MAX([first sizeWithAttributes:@{NSFontAttributeName:font}].width,[second sizeWithAttributes:@{NSFontAttributeName:font}].width));
    width=MIN(width,second?108:325);
    CGFloat margin=show?11:0;
    NSColor *indicator=statusColor();
    NSImage *img=[NSImage imageWithSize:NSMakeSize(width+margin+2,22) flipped:NO drawingHandler:^BOOL(NSRect rect){
        if(show){[indicator setFill];[[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(1,8,6,6)] fill];}
        NSMutableParagraphStyle *style=[NSMutableParagraphStyle new];
        style.alignment=NSTextAlignmentCenter;style.lineBreakMode=NSLineBreakByTruncatingTail;
        NSDictionary *attr=@{NSFontAttributeName:font,NSForegroundColorAttributeName:NSColor.labelColor,NSParagraphStyleAttributeName:style};
        [first drawInRect:NSMakeRect(margin,second?10:3,width+2,second?12:16) withAttributes:attr];
        if(second)[second drawInRect:NSMakeRect(margin,0,width+2,12) withAttributes:attr];
        return YES;
    }];
    item.button.image=img;item.button.imagePosition=NSImageOnly;
    if(pop.visible)dispatch_async(dispatch_get_main_queue(),^{alignIfOpen();});
}
static void ping(void){
    if(!routed || probe)return;
    nw_parameters_t params=nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL,NW_PARAMETERS_DEFAULT_CONFIGURATION);
    probe=nw_connection_create(nw_endpoint_create_host(host.UTF8String,"443"),params);
    nw_connection_set_queue(probe,dispatch_get_main_queue());
    __weak nw_connection_t weakProbe=probe;
    double start=CACurrentMediaTime();
    void (^finish)(BOOL)=^(BOOL ok){
        if(!probe || weakProbe!=probe)return;
        nw_connection_cancel(probe);probe=nil;
        if(ok){
            long ms=MAX(1,lround((CACurrentMediaTime()-start)*1000));
            latency.stringValue=[NSString stringWithFormat:@"%ld ms",ms];
            [samples addObject:@(ms)]; if(samples.count>16)[samples removeObjectAtIndex:0];
        }else{latency.stringValue=@"—";[samples removeAllObjects];}
        trace.needsDisplay=YES;updateIcon();
    };
    nw_connection_set_state_changed_handler(probe,^(nw_connection_state_t s,nw_error_t err){
        if(s==nw_connection_state_ready)finish(YES);
        if(s==nw_connection_state_failed)finish(NO);
    });
    nw_connection_start(probe);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,4*NSEC_PER_SEC),dispatch_get_main_queue(),^{finish(NO);});
}
static NSURLSessionDataTask *requestJSON(NSString *url,void (^callback)(NSDictionary *)){
    NSURL *target=[NSURL URLWithString:url];
    NSURLSessionDataTask *task=[session dataTaskWithURL:target completionHandler:^(NSData *data,NSURLResponse *r,NSError *err){
        BOOL ok=!err && data && [(NSHTTPURLResponse*)r statusCode]==200 && [r.URL.host isEqual:target.host];
        NSDictionary *result=ok?dictionary([NSJSONSerialization JSONObjectWithData:data options:0 error:nil]):@{};
        dispatch_async(dispatch_get_main_queue(),^{callback(result);});
    }];
    [task resume];return task;
}
static void loadProvider(void){
    if(testing)return;
    if(!address || ![defaults boolForKey:@"NetworkInfo"]){
        providerIP=nil;
        isp.stringValue=address?@"Enable in Advanced":@"—";kind.stringValue=@"—";return;
    }
    if([providerIP isEqual:address] && -[providerDate timeIntervalSinceNow]<3600)return;
    if(providerLoading)return;
    providerLoading=YES;isp.stringValue=@"Looking up…";kind.stringValue=@"—";
    NSString *expected=address;
    requestJSON(@"https://api.ipapi.is/",^(NSDictionary *d){
        providerLoading=NO;
        if(![address isEqual:expected]||![defaults boolForKey:@"NetworkInfo"]){loadProvider();return;}
        if(![stringValue(d[@"ip"]) isEqual:expected]){providerIP=nil;isp.stringValue=@"Unavailable";updateIcon();return;}
        providerIP=expected;providerDate=NSDate.date;
        NSDictionary *asn=dictionary(d[@"asn"]), *company=dictionary(d[@"company"]);
        isp.stringValue=stringValue(asn[@"org"])?:stringValue(company[@"name"])?:@"Unavailable";
        isp.toolTip=isp.stringValue;
        NSString *type=stringValue(company[@"type"])?:stringValue(asn[@"type"]);
        kind.stringValue=[d[@"is_datacenter"] isEqual:@YES]?@"Data center":[type.lowercaseString isEqual:@"isp"]?@"ISP":type.capitalizedString?:@"Unknown";
        updateIcon();
    });
}
static void notifyChange(void){
    if(testing||![defaults boolForKey:@"Alerts"]||!previousIP||[previousIP isEqual:address])return;
    UNMutableNotificationContent *content=[UNMutableNotificationContent new];
    content.title=@"Ipi";content.body=@"Your public IP address changed.";
    [UNUserNotificationCenter.currentNotificationCenter addNotificationRequest:[UNNotificationRequest requestWithIdentifier:@"IPChange" content:content trigger:nil] withCompletionHandler:nil];
}
static void handleLookup(NSDictionary *d){
    NSString *value=stringValue(d[@"ip"]);
    unsigned char buf[16];
    if(!value||!(inet_pton(AF_INET,value.UTF8String,buf)||inet_pton(AF_INET6,value.UTF8String,buf))){
        address=nil;emit(4);return;
    }
    address=value;lastCheck=NSDate.date;stale=NO;geoDelayed=NO;
    notifyChange();previousIP=value;
    city=stringValue(d[@"city"]);zone=stringValue(d[@"timezone"]);
    countryCode=stringValue(d[@"country_code"]).uppercaseString;
    flag=countryFlag(countryCode);
    NSMutableArray *parts=[NSMutableArray array];
    if(city)[parts addObject:city];
    if(stringValue(d[@"country"]))[parts addObject:d[@"country"]];
    NSString *name=parts.count?[parts componentsJoinedByString:@", "]:@"Location unavailable";
    place.stringValue=flag.length?[NSString stringWithFormat:@"%@  %@",flag,name]:name;
    place.toolTip=@"Approximate location of your public IP";
    loadProvider();emit(3);
}
// A TCP handshake measures latency. Only a valid HTTPS response establishes connectivity.
static BOOL validAddress(NSString *value){
    unsigned char buf[16];
    return value && (inet_pton(AF_INET,value.UTF8String,buf)||inet_pton(AF_INET6,value.UTF8String,buf));
}
static NSDictionary *traceFields(NSString *body){
    NSMutableDictionary *fields=[NSMutableDictionary dictionary];
    for(NSString *line in [body componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]){
        if([line hasPrefix:@"ip="])fields[@"ip"]=[line substringFromIndex:3];
        if([line hasPrefix:@"loc="])fields[@"country_code"]=[line substringFromIndex:4];
    }
    return validAddress(fields[@"ip"])?fields:nil;
}
static void applyTrace(NSDictionary *fields){
    NSString *value=fields[@"ip"];
    if(!value){
        stale=address && -lastCheck.timeIntervalSinceNow<300;
        if(!stale)address=nil;
        geoDelayed=NO;
        emit(4);return;
    }
    if(![address isEqual:value] || (fields[@"country_code"] && ![countryCode isEqual:fields[@"country_code"]])){
        NSMutableDictionary *minimal=[fields mutableCopy];
        NSString *code=fields[@"country_code"];
        if(code.length==2)minimal[@"country"]=[NSLocale.currentLocale localizedStringForCountryCode:code]?:code;
        handleLookup(minimal);
    }else{
        lastCheck=NSDate.date;stale=NO;emit(3);
    }
    geoDelayed=YES;
}
static void retryLater(NSUInteger token){
    if(retries>=2 || testing)return;
    NSInteger delay=retries++?30:8;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,delay*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        if(requestID==token && routed && !loading)check();
    });
}
static void resetRequests(void){
    requestID++;retries=0;loading=stale=geoDelayed=NO;
    [geoTask cancel];[traceTask cancel];geoTask=traceTask=nil;
}
static void check(void){
    if(testing)return;
    if(!routed){emit(1);return;}
    ping();
    if(loading)return;
    NSUInteger token=++requestID;
    loading=YES;ageText();
    if(!address && current!=3)emit(2);
    __block BOOL geoDone=NO,traceDone=NO,started=NO;
    __block NSDictionary *fallback=nil;
    void (^startTrace)(void)=^{
        if(started || token!=requestID || !loading)return;
        started=YES;
        NSURL *url=[NSURL URLWithString:@"https://geo.wp-statistics.com/cdn-cgi/trace"];
        NSMutableURLRequest *req=[NSMutableURLRequest requestWithURL:url];
        req.timeoutInterval=6;
        traceTask=[session dataTaskWithRequest:req completionHandler:^(NSData *data,NSURLResponse *r,NSError *error){
            NSString *body=(!error && [r.URL.host isEqual:host] && [(NSHTTPURLResponse*)r statusCode]==200 && data.length<8192)?
                [[NSString alloc]initWithData:data encoding:NSUTF8StringEncoding]:nil;
            dispatch_async(dispatch_get_main_queue(),^{
                if(token!=requestID || !loading)return;
                traceDone=YES;fallback=traceFields(body);
                if(fallback || geoDone)applyTrace(fallback);
                if(geoDone){loading=NO;retryLater(token);}
            });
        }];
        [traceTask resume];
    };
    NSString *db=dbKeys[indexFor(@"Database",dbKeys)];
    NSString *url=[NSString stringWithFormat:@"https://%@/api/lookup?format=json&db=%@",host,db];
    geoTask=requestJSON(url,^(NSDictionary *d){
        if(token!=requestID)return;
        geoDone=YES;
        if(validAddress(stringValue(d[@"ip"]))){
            loading=NO;retries=0;
            [traceTask cancel];handleLookup(d);
        }else if(traceDone){
            loading=NO;
            if(!fallback)applyTrace(nil);
            retryLater(token);
        }else startTrace();
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,2500*NSEC_PER_MSEC),dispatch_get_main_queue(),startTrace);
}
static void schedule(void){
    [background invalidate];
    NSInteger seconds=[intervals[indexFor(@"Interval",intervals)] integerValue];
    background=[NSTimer scheduledTimerWithTimeInterval:seconds repeats:YES block:^(NSTimer *t){if(routed)check();}];
    background.tolerance=MIN(10,seconds/10);
}
static void message(NSString *s){
    settingsMessage.stringValue=s;settingsMessage.toolTip=s;
}
static void updateCheck(void){
    if(testing)return;
    [defaults setObject:NSDate.date forKey:@"LastUpdateCheck"];
    [defaults setObject:@"Checking…" forKey:@"UpdateResult"];
    if(tab==3)message(@"Checking…");
    requestJSON(@"https://api.github.com/repos/veronalabs/ipi/releases/latest",^(NSDictionary *d){
        NSString *v=stringValue(d[@"tag_name"]);
        if([v hasPrefix:@"v"])v=[v substringFromIndex:1];
        NSString *localVersion=[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
        NSString *result=!v?@"No public release available":[v compare:localVersion options:NSNumericSearch]==NSOrderedDescending?[NSString stringWithFormat:@"Version %@ available on GitHub",v]:@"You’re up to date";
        [defaults setObject:result forKey:@"UpdateResult"];
        if(tab==3)message(result);
    });
}
static void ejectInstaller(unsigned attempt){
    // Only the installed app can eject an image. Require a read-only, matching installer.
    NSString *path=NSBundle.mainBundle.bundlePath;
    if(![path isEqual:@"/Applications/Ipi.app"] && ![path isEqual:[NSHomeDirectory() stringByAppendingPathComponent:@"Applications/Ipi.app"]])return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(attempt?3:1)*NSEC_PER_SEC),dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
        NSFileManager *fm=NSFileManager.defaultManager;
        for(NSURL *vol in [fm mountedVolumeURLsIncludingResourceValuesForKeys:nil options:0]){
            if(![vol.path hasPrefix:@"/Volumes/Ipi"])continue;
            NSNumber *ro=nil;
            if(![vol getResourceValue:&ro forKey:NSURLVolumeIsReadOnlyKey error:nil]||!ro.boolValue)continue;
            NSURL *marker=[vol URLByAppendingPathComponent:@".ipi-installer"];
            NSString *expected=[NSString stringWithFormat:@"%@.%@",NSBundle.mainBundle.bundleIdentifier,[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"]];
            if(![[NSString stringWithContentsOfURL:marker encoding:NSUTF8StringEncoding error:nil] isEqual:expected])continue;
            NSString *exe=[vol.path stringByAppendingPathComponent:@"Ipi.app/Contents/MacOS/ipi"];
            if(![fm contentsEqualAtPath:exe andPath:NSBundle.mainBundle.executablePath])continue;
            NSError *error=nil;
            if(![NSWorkspace.sharedWorkspace unmountAndEjectDeviceAtURL:vol error:&error]){
                if(attempt<3)ejectInstaller(attempt+1);
                else NSLog(@"Ipi installer still mounted: %@",error.localizedDescription);
            }
            break;
        }
    });
}
static NSPoint menuAnchor(NSRect button,NSRect screen,CGFloat width){
    CGFloat x=round(NSMidX(button)-width/2);
    return NSMakePoint(MAX(NSMinX(screen)+4,MIN(x,NSMaxX(screen)-width-4)),NSMinY(button)-6);
}
@interface Controller : NSObject <UNUserNotificationCenterDelegate>
@end
static Controller *controller;
@implementation Controller
- (void)openPanel:(BOOL)settings {
    showSettings(settings);clockText();ageText();
    if(testing)return;
    presentPanel();
    check();
    [timer invalidate];
    timer=[NSTimer scheduledTimerWithTimeInterval:5 repeats:YES block:^(NSTimer *t){clockText();ageText();ping();}];
}
- (void)openSettings:(id)sender {
    [self openPanel:YES];
}
- (NSMenu *)statusMenu {
    NSMenu *menu=[[NSMenu alloc] initWithTitle:@"Ipi"];
    [menu addItemWithTitle:@"Settings…" action:@selector(openSettings:) keyEquivalent:@","].target=self;
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"Quit Ipi" action:@selector(quit:) keyEquivalent:@"q"].target=self;
    return menu;
}
- (void)toggle:(id)sender {
    NSEvent *event=NSApp.currentEvent;
    if(sender && (event.type==NSEventTypeRightMouseUp ||
       (event.type==NSEventTypeLeftMouseUp && (event.modifierFlags & NSEventModifierFlagControl)))){
        dismissPanel();
        NSStatusBarButton *b=item.button;
        [b highlight:YES];
        NSMenu *menu=[self statusMenu];
        [menu update];
        NSRect screenButton=[b.window convertRectToScreen:[b convertRect:b.bounds toView:nil]];
        NSPoint anchor=menuAnchor(screenButton,b.window.screen.frame,menu.size.width);
        [menu popUpMenuPositioningItem:nil atLocation:anchor inView:nil];
        [b highlight:pop.visible];
        return;
    }
    if(pop.visible){dismissPanel();return;}
    [self openPanel:NO];
}

- (void)refresh:(id)sender{check();}
- (void)copyIP:(id)sender{
    NSString *text=sender==copyButton?address:local.stringValue;
    if(!text || [text isEqual:@"—"])return;
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:text forType:NSPasteboardTypeString];
    feedback.stringValue=@"Copied";
    NSUInteger n=++notice;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,1.5*NSEC_PER_SEC),dispatch_get_main_queue(),^{if(notice==n)ageText();});
}
- (void)quit:(id)sender{emit(5);}
- (void)settings:(id)sender{showSettings(!settingsOpen);}
- (void)chooseTab:(NSButton*)sender{tab=sender.tag;showSettings(YES);}
- (void)choose:(NSPopUpButton*)sender{
    NSString *key=@[@"Interval",@"Layout",@"Database"][sender.tag];
    [defaults setInteger:sender.indexOfSelectedItem forKey:key];
    if(sender.tag==0)schedule();
    if(sender.tag==1)updateIcon();
    if(sender.tag==2){resetRequests();check();showSettings(YES);message(@"Checking…");}
}
- (void)change:(NSSwitch*)sender{
    BOOL on=sender.state==NSControlStateValueOn;
    NSString *key=sender.identifier;
    if([key isEqual:@"Login"]){
        NSError *err=nil;
        if(on)[SMAppService.mainAppService registerAndReturnError:&err];
        else [SMAppService.mainAppService unregisterAndReturnError:&err];
        sender.state=SMAppService.mainAppService.status==SMAppServiceStatusEnabled;
        if(err)message(err.localizedDescription);
        else if(on&&!sender.state)message(@"Allow Ipi in System Settings → Login Items");
        return;
    }
    if([key isEqual:@"Alerts"] && on){
        [UNUserNotificationCenter.currentNotificationCenter requestAuthorizationWithOptions:UNAuthorizationOptionAlert completionHandler:^(BOOL granted,NSError *err){
            dispatch_async(dispatch_get_main_queue(),^{
                [defaults setBool:granted forKey:@"Alerts"];
                sender.state=granted;
                if(!granted && tab==0)message(@"Notifications are disabled in System Settings.");
            });
        }];
        return;
    }
    [defaults setBool:on forKey:key];
    if([key isEqual:@"NetworkInfo"])loadProvider();
    if([key isEqual:@"Updates"] && on)updateCheck();
    updateIcon();
}
- (void)userNotificationCenter:(UNUserNotificationCenter*)center willPresentNotification:(UNNotification*)notification withCompletionHandler:(void (^)(UNNotificationPresentationOptions))completionHandler{
    completionHandler(UNNotificationPresentationOptionBanner);
}
- (void)updates:(id)sender{updateCheck();}
- (void)test:(id)sender{message(@"Checking…");check();}
- (void)link:(NSButton*)sender{
    dismissPanel();
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:sender.tag?@"https://github.com/veronalabs/ipi":sender.tag==2?@"https://ipi.veronalabs.com":@"https://veronalabs.com"]];
}
@end
// Animate only the artwork so the button can receive clicks at zero opacity.
@interface MakerButton : NSButton
@property(nonatomic,strong) NSTrackingArea *tracking;
@property(nonatomic,strong) NSImageView *mark;
@end
@interface MakerImage : NSImageView @end
@implementation MakerImage
- (NSView *)hitTest:(NSPoint)point {return nil;}
@end
@implementation MakerButton
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if(self.tracking)[self removeTrackingArea:self.tracking];
    self.tracking=[[NSTrackingArea alloc]initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited|NSTrackingActiveAlways|NSTrackingInVisibleRect owner:self userInfo:nil];
    [self addTrackingArea:self.tracking];
}
- (void)fadeTo:(CGFloat)alpha {
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx){
        ctx.duration=NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion?0:.18;
        self.mark.animator.alphaValue=alpha;
    } completionHandler:nil];
}
- (void)mouseEntered:(NSEvent*)e {[self fadeTo:1];}
- (void)mouseExited:(NSEvent*)e {[self fadeTo:.55];}
- (void)resetCursorRects {[self addCursorRect:self.bounds cursor:NSCursor.pointingHandCursor];}
@end

@interface Sheet : NSView @end
@implementation Sheet
-(BOOL)isFlipped{return YES;}
@end
static NSTextField *label(NSString *text,int x,int y,int w,int size,BOOL right){
    NSTextField *l=[NSTextField labelWithString:text];
    l.frame=NSMakeRect(x,y,w,size+6);l.font=[NSFont systemFontOfSize:size weight:NSFontWeightRegular];
    l.alignment=right?NSTextAlignmentRight:NSTextAlignmentLeft;
    l.lineBreakMode=NSLineBreakByTruncatingMiddle;
    [view addSubview:l];return l;
}
static NSTextField *caption(NSString *text,int x,int y,int w){
    NSTextField *l=label(text,x,y,w,13,NO);l.textColor=NSColor.secondaryLabelColor;return l;
}
static NSTextField *center(NSString *s,int y,int size){
    NSTextField *l=label(s,12,y,288,size,NO);l.alignment=NSTextAlignmentCenter;return l;
}
static NSTextField *row(NSString *s,int y){
    caption(s,17,y,110);return label(@"—",107,y,188,13,YES);
}
static NSButton *button(NSString *icon,NSString *title,SEL action,int x,int y,int w){
    NSButton *b=[NSButton buttonWithTitle:title target:controller action:action];
    if(icon){b.image=[NSImage imageWithSystemSymbolName:icon accessibilityDescription:nil];b.imagePosition=title.length?NSImageLeading:NSImageOnly;}
    b.frame=NSMakeRect(x,y,w,28);b.bordered=NO;b.focusRingType=NSFocusRingTypeNone;
    [view addSubview:b];return b;
}
static void divider(int y){
    NSView *line=[[NSView alloc]initWithFrame:NSMakeRect(18,y,276,1)];
    line.wantsLayer=YES;line.layer.backgroundColor=[NSColor colorWithWhite:1 alpha:.13].CGColor;
    [view addSubview:line];
}
static void imageView(NSImage *img,int x,int y,int w,CGFloat opacity){
    NSImageView *v=[[NSImageView alloc]initWithFrame:NSMakeRect(x,y,w,w)];
    v.image=img;v.alphaValue=opacity;v.imageScaling=NSImageScaleProportionallyUpOrDown;[view addSubview:v];
}
static void setting(NSString *name,NSString *key,int y){
    label(name,17,y+2,230,13,NO);
    NSSwitch *s=[[NSSwitch alloc]initWithFrame:NSMakeRect(252,y,42,22)];
    s.identifier=key;s.target=controller;s.action=@selector(change:);
    s.accessibilityLabel=name;
    s.state=[key isEqual:@"Login"]?(!testing && SMAppService.mainAppService.status==SMAppServiceStatusEnabled):[defaults boolForKey:key];
    [view addSubview:s];
}
static void picker(NSString *name,NSArray *choices,NSString *key,int tag,int y){
    label(name,17,y+3,126,13,NO);
    NSPopUpButton *p=[[NSPopUpButton alloc]initWithFrame:NSMakeRect(149,y,148,25) pullsDown:NO];
    [p addItemsWithTitles:choices];[p selectItemAtIndex:indexFor(key,choices)];
    p.tag=tag;p.target=controller;p.action=@selector(choose:);p.accessibilityLabel=name;
    [view addSubview:p];
}
static void primary(NSString *text,SEL action,int y){
    NSButton *b=button(nil,text,action,18,y,276);
    b.wantsLayer=YES;b.layer.cornerRadius=9;b.layer.backgroundColor=mint().CGColor;
    b.contentTintColor=NSColor.blackColor;b.appearance=[NSAppearance appearanceNamed:NSAppearanceNameAqua];
}
static void showSettings(BOOL visible){
    settingsOpen=visible;mainView.hidden=visible;
    [prefs removeFromSuperview];settingsMessage=nil;
    int height=visible?((int[]){278,216,382,408})[tab]:386;
    NSSize size=NSMakeSize(312,height);
    [root setFrameSize:size];
    alignPanel();
    if(!visible){view=mainView;mainView.frame=root.bounds;return;}
    prefs=[[Sheet alloc]initWithFrame:root.bounds];[root addSubview:prefs];view=prefs;
    NSTextField *title=label(@"Settings",48,15,216,14,NO);
    title.alignment=NSTextAlignmentCenter;title.font=[NSFont boldSystemFontOfSize:14];
    button(@"xmark",@"",@selector(settings:),270,9,32).accessibilityLabel=@"Close settings";
    NSView *bar=[[NSView alloc]initWithFrame:NSMakeRect(14,48,284,28)];
    bar.wantsLayer=YES;bar.layer.cornerRadius=8;
    bar.layer.backgroundColor=[NSColor colorWithWhite:1 alpha:.08].CGColor;
    [view addSubview:bar];
    NSArray *titles=@[@"General",@"Appearance",@"Advanced",@"About"];
    int x=16;
    for(int i=0;i<4;i++){
        int w=((int[]){62,86,78,54})[i];
        NSButton *segment=button(nil,titles[i],@selector(chooseTab:),x,50,w);
        segment.tag=i;
        segment.frame=NSMakeRect(x,50,w,24);
        segment.font=[NSFont systemFontOfSize:11 weight:NSFontWeightSemibold];
        [segment setAccessibilitySelected:i==tab];
        if(i==tab){
            segment.wantsLayer=YES;segment.layer.cornerRadius=6;
            segment.layer.backgroundColor=[NSColor colorWithWhite:1 alpha:.17].CGColor;
        }
        x+=w;
    }
    if(tab==0){
        setting(@"Open at login",@"Login",95);
        picker(@"Refresh interval",@[@"30 sec",@"1 min",@"5 min",@"15 min"],@"Interval",0,131);
        setting(@"Notify on IP change",@"Alerts",170);
        settingsMessage=center(@"",207,11);
    }else if(tab==1){
        picker(@"Menu bar layout",layouts,@"Layout",1,94);
        setting(@"Show status dot",@"Dot",132);
    }else if(tab==2){
        picker(@"Geo IP database",databases,@"Database",2,95);
        caption(@"Location via geo.wp-statistics.com",17,128,280);
        primary(@"Test selected database",@selector(test:),157);
        settingsMessage=center(address?place.stringValue:@"",196,12);
        divider(224);
        setting(@"ISP and network type",@"NetworkInfo",241);
        caption(@"Optional lookup via ipapi.is. This service",17,274,282);
        caption(@"will see your public IP address.",17,294,282);
    }else{
        imageView(NSApp.applicationIconImage,120,87,72,1);
        center(@"Ipi",160,21).font=[NSFont boldSystemFontOfSize:21];
        NSDictionary *info=NSBundle.mainBundle.infoDictionary;
        center([NSString stringWithFormat:@"Version %@ (%@) · Preview",info[@"CFBundleShortVersionString"],info[@"CFBundleVersion"]],189,12).textColor=NSColor.secondaryLabelColor;
        primary(@"Check for Updates…",@selector(updates:),220);
        settingsMessage=center([defaults stringForKey:@"UpdateResult"]?:@"Checks GitHub releases",258,12);
        setting(@"Automatic update checks",@"Updates",286);
        button(nil,@"Website ↗",@selector(link:),65,321,89).tag=2;
        button(nil,@"GitHub ↗",@selector(link:),157,321,89).tag=1;
    }
    settingsMessage.textColor=NSColor.secondaryLabelColor;
    divider(height-46);
    NSImage *logo=[[NSImage alloc]initWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"veronalabs" ofType:@"svg"]];
    logo.template=YES;
    logo.size=NSMakeSize(15,15);
    MakerButton *maker=[[MakerButton alloc]initWithFrame:NSMakeRect(10,height-37,34,28)];
    maker.title=@"";maker.bordered=NO;maker.target=controller;maker.action=@selector(link:);
    maker.mark=[[MakerImage alloc]initWithFrame:NSMakeRect(9,6,15,15)];
    maker.mark.image=logo;maker.mark.contentTintColor=NSColor.whiteColor;maker.mark.alphaValue=.55;
    [maker addSubview:maker.mark];[view addSubview:maker];
    maker.accessibilityLabel=@"VeronaLabs website";maker.toolTip=@"https://veronalabs.com";
    button(nil,@"Quit Ipi",@selector(quit:),230,height-37,73);
}
static void mainPanel(void){
    root=[[Sheet alloc]initWithFrame:NSMakeRect(0,0,312,386)];
    root.frameOrigin=NSMakePoint(0,11);
    root.appearance=[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    mainView=[[Sheet alloc]initWithFrame:root.bounds];view=mainView;[root addSubview:view];
    [bubble addSubview:root];
    dot=[[NSView alloc]initWithFrame:NSMakeRect(19,22,9,9)];dot.wantsLayer=YES;dot.layer.cornerRadius=4.5;[view addSubview:dot];
    state=label(@"Checking…",34,16,112,15,NO);state.font=[NSFont boldSystemFontOfSize:15];
    match=label(@"",143,18,152,12,YES);match.textColor=NSColor.secondaryLabelColor;
    caption(@"Public IP",17,56,70);
    ip=label(@"—",80,52,182,18,YES);
    copyButton=button(@"doc.on.doc",@"",@selector(copyIP:),263,49,38);copyButton.toolTip=@"Copy public IP";copyButton.accessibilityLabel=copyButton.toolTip;
    place=label(@"Looking up location…",17,82,278,14,NO);place.textColor=[NSColor colorWithWhite:.86 alpha:1];
    divider(113);
    zoneLabel=row(@"Time zone",126);localTime=row(@"Local time",154);macZone=row(@"Mac time zone",182);
    divider(211);
    isp=row(@"ISP / host",224);kind=row(@"Network type",252);local=row(@"Local IP",280);
    button(nil,@"",@selector(copyIP:),105,275,190).toolTip=@"Copy local IP";
    caption(@"Latency",17,308,90);latency=label(@"—",217,308,78,13,YES);
    latency.toolTip=@"TCP connection time to geo.wp-statistics.com:443, including DNS";
    trace=[[Trace alloc]initWithFrame:NSMakeRect(111,307,85,21)];[view addSubview:trace];
    divider(337);
    button(@"arrow.clockwise",@" Check again",@selector(refresh:),14,347,113);
    feedback=label(@"",132,353,126,12,YES);feedback.textColor=NSColor.secondaryLabelColor;
    NSButton *gear=button(@"gearshape",@"",@selector(settings:),262,347,40);gear.toolTip=@"Settings";gear.accessibilityLabel=gear.toolTip;
}
uint32_t ipi_next(void){
    while(!events.count){
        @autoreleasepool {
            NSEvent *e=[NSApp nextEventMatchingMask:NSEventMaskAny untilDate:NSDate.distantFuture inMode:NSDefaultRunLoopMode dequeue:YES];
            if(e)[NSApp sendEvent:e];[NSApp updateWindows];
        }
    }
    uint32_t e=events.firstObject.unsignedIntValue;[events removeObjectAtIndex:0];return e;
}
void ipi_display(uint32_t s){
    @autoreleasepool {
        current=s;
        state.stringValue=@[@"",@"Offline",@"Checking…",@"Online",@"Unverified"][s];
        dot.layer.backgroundColor=statusColor().CGColor;
        ip.stringValue=address?:@"—";ip.toolTip=address;
        ip.font=[NSFont monospacedSystemFontOfSize:address.length>16?13:18 weight:NSFontWeightSemibold];
        copyButton.enabled=address!=nil && !stale;
        if(!address){
            zone=city=flag=countryCode=nil;
            place.stringValue=s==1?@"No network connection":s==2?@"Looking up location…":@"HTTPS checks unavailable";
            isp.stringValue=kind.stringValue=@"—";
            providerIP=nil;
        }
        if(tab==2 && settingsOpen)message(geoDelayed?@"Database delayed · retrying":place.stringValue);
        clockText();if(stale)match.stringValue=@"Last known location";ageText();updateIcon();
    }
}
#ifdef IPI_QA
static void snapshot(NSString *file){
    bubble.tip=156;[bubble setNeedsDisplay:YES];[bubble layoutSubtreeIfNeeded];
    NSSize size=bubble.bounds.size;
    NSBitmapImageRep *rep=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:size.width*2 pixelsHigh:size.height*2 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    rep.size=size;
    [bubble cacheDisplayInRect:bubble.bounds toBitmapImageRep:rep];
    [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[@"build.noindex/" stringByAppendingString:file] atomically:YES];
}
static void testPanel(void){
    alignPanel();
    for(NSNumber *x in @[@340,@840,@985]){
        CGFloat tip;
        NSRect buttonRect=NSMakeRect(x.doubleValue,876,63,24);
        NSRect panelRect=anchoredFrame(buttonRect,NSMakeRect(0,0,1080,900),NSMakeSize(312,386),&tip);
        NSCAssert(fabs(panelRect.origin.x+tip-NSMidX(buttonRect))<0.01,@"arrow aligned");
    }
    handleLookup(@{@"ip":@"203.0.113.42",@"city":@"Tallinn",@"country":@"Estonia",@"country_code":@"EE",@"timezone":@"Europe/Tallinn"});
    local.stringValue=@"192.168.1.24";latency.stringValue=@"24 ms";isp.stringValue=@"Telia Eesti";kind.stringValue=@"ISP";
    [samples addObjectsFromArray:@[@24,@27,@31,@22,@24,@33,@48,@27,@29,@30,@26,@33,@21,@26,@23,@24]];
    ipi_display(ipi_next());
    NSCAssert([flag isEqual:@"🇪🇪"] && [localTime.stringValue hasPrefix:@"Tallinn"],@"city/flag");
    snapshot(@"network.png");
    handleLookup(@{@"ip":@"128.32.0.1",@"city":@"Berkeley",@"country":@"United States",@"country_code":@"US",@"timezone":@"America/Los_Angeles"});
    ipi_display(ipi_next());
    macZone.stringValue=zone;match.stringValue=@"Time zones match";
    localTime.stringValue=@"Berkeley · 09:41 · UTC−8";
    isp.stringValue=@"UC Berkeley";kind.stringValue=@"Education";
    snapshot(@"website.png");
    NSMenu *menu=[controller statusMenu];
    NSPoint pos=menuAnchor(NSMakeRect(510,876,80,24),NSMakeRect(0,0,1080,900),140);
    NSCAssert(pos.x+70==550 && pos.y<876,@"shortcut menu centered below button");
    NSCAssert(menu.numberOfItems==3 && [menu itemAtIndex:1].separatorItem && [menu itemAtIndex:2].action==@selector(quit:),@"quick menu");
    [menu performActionForItemAtIndex:0];
    NSCAssert(settingsOpen && !prefs.hidden,@"right-click settings");
    showSettings(NO);
    handleLookup(@{@"ip":@"203.0.113.42",@"city":@"Tallinn",@"country":@"Estonia",@"country_code":@"EE",@"timezone":@"Europe/Tallinn"});
    ipi_display(ipi_next());
    for(tab=0;tab<4;tab++){
        showSettings(YES);
        snapshot([NSString stringWithFormat:@"tab%ld.png",tab]);
        if(tab==2){
            for(NSView *v in prefs.subviews)if([v.identifier isEqual:@"NetworkInfo"]){
                ((NSSwitch*)v).state=NSControlStateValueOn;
                [controller change:(NSSwitch*)v];
            }
        }
        NSButton *close=nil,*brand=nil;
        for(NSView *v in prefs.subviews)if([v isKindOfClass:NSButton.class]){
            if([(NSButton*)v action]==@selector(settings:))close=(NSButton*)v;
            if([v.toolTip isEqual:@"https://veronalabs.com"])brand=(NSButton*)v;
        }
        NSCAssert(brand && brand.action==@selector(link:),@"logo action");
        NSCAssert([prefs hitTest:NSMakePoint(27,prefs.frame.size.height-23)]==brand,@"logo hit target");
        NSCAssert(close && [prefs hitTest:NSMakePoint(286,23)]==close,@"close hit target");
        [close performClick:nil];
        NSCAssert(!settingsOpen&&!mainView.hidden&&root.frame.size.height==386,@"settings dismissed");
    }
    showSettings(NO);
    for(int i=0;i<layouts.count;i++){
        [defaults setInteger:i forKey:@"Layout"];updateIcon();
        NSCAssert(item.button.image.size.width>10,@"status image");
    }
    NSCAssert(!traceFields(@"<html>sign in</html>"),@"reject captive login");
    applyTrace(traceFields(@"ip=203.0.113.42\nloc=EE\n"));ipi_display(ipi_next());
    NSCAssert(current==3 && [city isEqual:@"Tallinn"] && geoDelayed,@"retain verified location");
    applyTrace(traceFields(@"ip=203.0.113.43\nloc=DE\n"));ipi_display(ipi_next());
    NSCAssert(current==3 && !city && [flag isEqual:@"🇩🇪"],@"changed location");
    applyTrace(nil);ipi_display(ipi_next());
    NSCAssert(current==4 && stale && !copyButton.enabled,@"unconfirmed IP not copyable");
    address=nil;ipi_display(1);NSCAssert(!copyButton.enabled&&!zone,@"offline clears data");
    exit(0);
}
#endif
void ipi_init(void){
    [NSApplication sharedApplication];NSApp.activationPolicy=NSApplicationActivationPolicyAccessory;
    defaults=NSUserDefaults.standardUserDefaults;
#ifdef IPI_QA
    testing=YES;defaults=[[NSUserDefaults alloc]initWithSuiteName:@"com.veronalabs.ipi.test"];
    [defaults removePersistentDomainForName:@"com.veronalabs.ipi.test"];
#endif
    [defaults registerDefaults:@{@"Layout":@5,@"Dot":@YES,@"Database":@0,@"Interval":@1}];
    layouts=@[@"Stacked",@"Inline",@"Flag only",@"Latency only",@"Provider",@"Flag + ping",@"IP",@"Time zone"];
    databases=@[@"IP2Location",@"MaxMind",@"DB-IP"];
    dbKeys=@[@"ip2location",@"maxmind",@"dbip"];
    intervals=@[@30,@60,@300,@900];
    events=[NSMutableArray new];samples=[NSMutableArray new];controller=[Controller new];
    item=[NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    item.button.target=controller;item.button.action=@selector(toggle:);
    [item.button sendActionOn:NSEventMaskLeftMouseUp|NSEventMaskRightMouseUp];
    initPanel();
    mainPanel();ipi_display(2);
    [NSApp finishLaunching];
#ifdef IPI_QA
    testPanel();
#endif
    UNUserNotificationCenter.currentNotificationCenter.delegate=controller;
    NSURLSessionConfiguration *config=NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.timeoutIntervalForRequest=12;config.timeoutIntervalForResource=16;session=[NSURLSession sessionWithConfiguration:config];
    monitor=nw_path_monitor_create();
    nw_path_monitor_set_queue(monitor,dispatch_get_main_queue());
    nw_path_monitor_set_update_handler(monitor,^(nw_path_t path){
        resetRequests();if(probe)nw_connection_cancel(probe);probe=nil;
        [samples removeAllObjects];trace.needsDisplay=YES;latency.stringValue=@"—";address=nil;
        routed=nw_path_get_status(path)==nw_path_status_satisfied;
        __block NSString *iface=nil;
        nw_path_enumerate_interfaces(path,^bool(nw_interface_t i){
            if(nw_path_uses_interface_type(path,nw_interface_get_type(i))){iface=@(nw_interface_get_name(i));return false;}return true;
        });
        local.stringValue=routed?localIP(iface):@"—";local.toolTip=local.stringValue;
        check();
    });
    nw_path_monitor_start(monitor);schedule();
    void (^automatic)(NSTimer*)=^(NSTimer *t){
        NSDate *last=[defaults objectForKey:@"LastUpdateCheck"];
        if([defaults boolForKey:@"Updates"] && (!last||-[last timeIntervalSinceNow]>86400))updateCheck();
    };
    automatic(nil);
    [NSTimer scheduledTimerWithTimeInterval:3600 repeats:YES block:automatic];
    ejectInstaller(0);
    dispatch_async(dispatch_get_main_queue(),^{[controller toggle:nil];});
}
#ifdef IPI_QA
int main(void){@autoreleasepool {ipi_init();}return 0;}
#endif
