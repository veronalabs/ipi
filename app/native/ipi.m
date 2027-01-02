#import <AppKit/AppKit.h>
#import <Network/Network.h>
#import <SystemConfiguration/SystemConfiguration.h>
#import <QuartzCore/QuartzCore.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <netdb.h>
#include <arpa/inet.h>

static NSStatusItem *item;
static NSPanel *pop;
static NSTextField *state,*ip,*ip6,*place,*latency,*feedback;
static NSView *dot;
static NSButton *copyButton,*copy6;
static NSString *otherAddress,*activeInterface;
static int requestedFamily;
static NSView *details;
static NSTextField *localAddressLabel,*interfaceLabel;
static NSButton *moreButton;
static NSView *footer;
static NSString *interfaceType;
static NSMutableArray<NSNumber *> *events;
static nw_path_monitor_t monitor;
static NSURLSessionDataTask *probe;
static NSURLSession *latencySession;
static NSURLSession *session;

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
static void updateLocalDetails(void){
    if(!details || details.hidden)return;
    NSString *addressText=nil;
    struct ifaddrs *list=NULL;
    if(activeInterface && getifaddrs(&list)==0){
        for(struct ifaddrs *a=list;a;a=a->ifa_next){
            if(!a->ifa_addr || !(a->ifa_flags & IFF_UP) || ![activeInterface isEqual:@(a->ifa_name)])continue;
            int family=a->ifa_addr->sa_family;
            if(family!=AF_INET && family!=AF_INET6)continue;
            char name[NI_MAXHOST];
            if(getnameinfo(a->ifa_addr,a->ifa_addr->sa_len,name,sizeof(name),NULL,0,NI_NUMERICHOST))continue;
            if(family==AF_INET){addressText=@(name);break;}
            if(!addressText || !IN6_IS_ADDR_LINKLOCAL(&((struct sockaddr_in6*)a->ifa_addr)->sin6_addr))addressText=@(name);
        }
        freeifaddrs(list);
    }
    localAddressLabel.stringValue=addressText?:@"—";
    localAddressLabel.toolTip=addressText;
    interfaceLabel.stringValue=interfaceType && activeInterface?[NSString stringWithFormat:@"%@ · %@",interfaceType,activeInterface]:activeInterface?:@"—";
    interfaceLabel.toolTip=interfaceLabel.stringValue;
}
#import <ServiceManagement/ServiceManagement.h>
#import <UserNotifications/UserNotifications.h>

static NSUserDefaults *defaults;
static NSView *root,*view,*mainView,*prefs;
static NSImageView *matchIcon;
static NSTextField *zoneLabel,*localTime,*macZone,*isp,*kind,*match,*settingsMessage;
static NSString *flag,*countryCode,*city,*zone,*previousIP,*providerIP;
static NSString *syncIP,*syncStatus;
static NSTask *zoneTask;
static NSDate *lastCheck,*providerDate;
static SCDynamicStoreRef networkStore;
static NSURLSession *lookupSession;
static NSInteger tab;
static BOOL testing,settingsOpen,loading,providerLoading;
static BOOL geoDelayed,stale;
static NSUInteger requestID,retries;
static NSURLSessionDataTask *geoTask,*traceTask;
static NSArray *layouts,*databases,*dbKeys;
static BOOL screensAsleep;
static NSTimer *latencyTimer;
static NSString *lastLatency;
static double latencyTime;
static BOOL latencyMissed;
static void updateLatencyTimer(void);
#include "panel.h"
static void check(void);
static void showSettings(BOOL visible);
static void showDetails(void);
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
static void showZoneStatus(NSString *status,BOOL matches){
    match.stringValue=status;
    matchIcon.hidden=!matches;
    if(matches){
        CGFloat width=ceil([status sizeWithAttributes:@{NSFontAttributeName:match.font}].width);
        matchIcon.frame=NSMakeRect(NSMaxX(match.frame)-width-22,NSMinY(match.frame)+1,14,14);
    }
}
static void clockText(void){
    NSTimeZone *tz=zone?[NSTimeZone timeZoneWithName:zone]:nil;
    NSTimeZone *here=NSTimeZone.localTimeZone;
    macZone.stringValue=here.name;
    zoneLabel.stringValue=zone?:@"—";
    if(!tz){
        localTime.stringValue=@"—";
        showZoneStatus(address?@"IP estimate":@"",NO);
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
    BOOL matches=!stale && [tz.name isEqual:here.name];
    showZoneStatus(stale?@"Last known location":matches?@"Time zones match":@"Time zones differ",matches);
}
static void syncFeedback(NSString *status){
    syncStatus=status;
    if(settingsOpen && tab==0)settingsMessage.stringValue=status?:@"";
}
static void resetZoneSync(void){
    if(zoneTask.running)[zoneTask terminate];
    zoneTask=nil;
    syncIP=nil;
    syncFeedback(nil);
}
static void syncTimeZone(void){
    if(![defaults boolForKey:@"SyncTimeZone"] || !address || stale || geoDelayed)return;
    if([syncIP isEqual:address])return;
    if(!zone || !([NSTimeZone.knownTimeZoneNames containsObject:zone] || [zone isEqual:@"UTC"]))return;
    syncIP=address;
    if([NSTimeZone.systemTimeZone.name isEqual:zone])return;
    if(testing)return;
    // Pass the validated identifier as data to a fixed AppleScript.
    NSTask *task=[NSTask new];
    task.executableURL=[NSURL fileURLWithPath:@"/usr/bin/osascript"];
    NSString *script=@"on run argv\n"
        "do shell script (\"/usr/sbin/systemsetup -settimezone \" & quoted form of (item 1 of argv)) "
        "with administrator privileges with prompt \"Ipi wants to sync your Mac time zone with your public IP.\"\nend run";
    task.arguments=@[@"-e",script,zone];
    NSString *target=zone;
    task.terminationHandler=^(NSTask *finished){
        dispatch_async(dispatch_get_main_queue(),^{
            if(finished!=zoneTask)return;
            zoneTask=nil;
            [NSTimeZone resetSystemTimeZone];
            clockText();
            BOOL applied=finished.terminationStatus==0 && [NSTimeZone.systemTimeZone.name isEqual:target];
            syncFeedback(applied?@"Mac time zone synced.":@"Sync failed. Toggle off and on to retry.");
        });
    };
    zoneTask=task;
    if([task launchAndReturnError:nil]){
        syncFeedback(@"Waiting for administrator approval…");
    }else{
        zoneTask=nil;
        syncFeedback(@"Sync failed. Toggle off and on to retry.");
    }
}
static void ageText(void){
    if(stale){feedback.stringValue=@"Last known IP";return;}
    if(geoDelayed){feedback.stringValue=@"Location delayed";return;}
    if(loading){feedback.stringValue=@"";return;}
    if(current!=3){feedback.stringValue=current==4?@"Check failed":current==1?@"Offline":@"";return;}
    NSInteger secs=-[lastCheck timeIntervalSinceNow];
    feedback.stringValue=secs<10?@"Just now":secs<60?[NSString stringWithFormat:@"%ld sec ago",secs]:[NSString stringWithFormat:@"%ld min ago",secs/60];
}
static NSColor *statusColor(void){
    return current==3?mint():current==1?NSColor.systemRedColor:NSColor.systemOrangeColor;
}
static BOOL showsLatency(NSInteger layout){
    return layout==0 || layout==1 || layout==3 || layout==4 || layout==5;
}
static void updateIcon(void){
    NSInteger layout=indexFor(@"Layout",layouts);
    NSString *ms=lastLatency?:(routed?@"…":@"—");
    BOOL cached=lastLatency && latencyMissed;
    NSString *cc=countryCode?:@"—";
    NSString *symbol=flag.length?flag:cc;
    NSString *first=@"",*second=nil;
    if(current==4 && ![ms isEqual:@"—"])first=[@"? " stringByAppendingString:ms];
    else if(current!=3)first=current==1?@"OFF":current==4?@"?":@"…";
    else switch(layout){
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
    if(cached && (current==4 || (current==3 && showsLatency(layout))))
        title=[title stringByAppendingString:@" (last measured)"];
    item.button.toolTip=[NSString stringWithFormat:@"Ipi · %@ · %@",state.stringValue,title];
    item.button.accessibilityLabel=item.button.toolTip;
    NSFont *font=[NSFont monospacedDigitSystemFontOfSize:second?9.5:12 weight:NSFontWeightSemibold];
    // Reserve the entire four-digit range of the HTTPS probe.
    BOOL timed=current==4 || (current==3 && showsLatency(layout));
    NSString *prefix=@"";
    if(current==4)prefix=@"? ";
    else if(layout==1)prefix=[cc stringByAppendingString:@"  "];
    else if(layout==4 || layout==5)prefix=[symbol stringByAppendingString:layout==4?@"  ":@" "];
    NSDictionary *metrics=@{NSFontAttributeName:font};
    CGFloat slot=ceil([@"8888 ms" sizeWithAttributes:metrics].width);
    CGFloat line=ceil([prefix sizeWithAttributes:metrics].width)+slot;
    CGFloat width=timed?line:[first sizeWithAttributes:metrics].width;
    if(second)width=MAX(width,[first sizeWithAttributes:metrics].width);
    width=MIN(ceil(width),second?108:325);
    CGFloat margin=show?11:0;
    NSColor *indicator=statusColor();
    NSImage *img=[NSImage imageWithSize:NSMakeSize(width+margin+2,22) flipped:NO drawingHandler:^BOOL(NSRect rect){
        if(show){[indicator setFill];[[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(1,8,6,6)] fill];}
        NSMutableParagraphStyle *style=[NSMutableParagraphStyle new];
        style.alignment=NSTextAlignmentCenter;style.lineBreakMode=NSLineBreakByTruncatingTail;
        NSDictionary *attr=@{NSFontAttributeName:font,NSForegroundColorAttributeName:NSColor.labelColor,NSParagraphStyleAttributeName:style};
        if(second || !timed)
            [first drawInRect:NSMakeRect(margin,second?10:3,width+2,second?12:16) withAttributes:attr];
        if(timed){
            CGFloat x=margin+1+floor((width-line)/2),y=second?0:3,h=second?12:16;
            if(prefix.length)[prefix drawInRect:NSMakeRect(x,y,line-slot,h) withAttributes:attr];
            style.alignment=NSTextAlignmentRight;
            [ms drawInRect:NSMakeRect(x+line-slot,y,slot,h) withAttributes:attr];
        }
        return YES;
    }];
    BOOL resized=item.button.image.size.width!=img.size.width;
    item.button.image=img;item.button.imagePosition=NSImageOnly;
    if(resized && pop.visible)dispatch_async(dispatch_get_main_queue(),^{alignIfOpen();});
}
static BOOL needsProbe(void){
    return (pop.visible && !settingsOpen) || current==4 ||
           (current==3 && showsLatency(indexFor(@"Layout",layouts)));
}
static void displayLatency(double now){
    long age=MAX(0,(long)(now-latencyTime));
    if(lastLatency && age>=10)latencyMissed=YES;
    NSString *value=lastLatency?:(!routed?@"—":latencyMissed?@"Retrying…":@"Measuring…");
    if(lastLatency && latencyMissed){
        long amount=age<60?age:age<3600?age/60:age/3600;
        NSString *unit=age<60?@"s":age<3600?@"min":@"h";
        value=[NSString stringWithFormat:@"%@ · %ld %@ ago",lastLatency,amount,unit];
    }
    if([latency.stringValue isEqual:value])return;
    latency.stringValue=value;
    if(current==4 || (current==3 && showsLatency(indexFor(@"Layout",layouts))))updateIcon();
}
static void recordLatency(long ms,double now){
    latencyMissed=ms<=0;
    if(ms>0){
        lastLatency=[NSString stringWithFormat:@"%ld ms",ms];
        latencyTime=now;
    }
    displayLatency(now);
}
static void resetLatency(void){
    [probe cancel];
    [latencySession invalidateAndCancel];latencySession=nil;
    probe=nil;
    lastLatency=nil;
    latencyMissed=NO;
    displayLatency(CACurrentMediaTime());
}
static void ping(void){
    if(!routed || screensAsleep || probe)return;
    // Reuse the HTTPS connection so each sample need not open a new proxy tunnel.
    if(!latencySession){
        NSURLSessionConfiguration *config=NSURLSessionConfiguration.ephemeralSessionConfiguration;
        config.URLCache=nil;
        config.HTTPCookieStorage=nil;
        config.timeoutIntervalForResource=9;
        latencySession=[NSURLSession sessionWithConfiguration:config];
    }
    NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://geo.wp-statistics.com/"]];
    request.HTTPMethod=@"HEAD";
    [request setValue:@"text/html" forHTTPHeaderField:@"Accept"];
    double start=CACurrentMediaTime();
    __block __weak NSURLSessionDataTask *pending;
    probe=[latencySession dataTaskWithRequest:request completionHandler:^(NSData *data,NSURLResponse *response,NSError *error){
        double end=CACurrentMediaTime();
        BOOL ok=!error && [response.URL isEqual:request.URL] && [(NSHTTPURLResponse *)response statusCode]==200;
        dispatch_async(dispatch_get_main_queue(),^{
            if(!probe || pending!=probe)return;
            probe=nil;
            recordLatency(ok?MAX(1,lround((end-start)*1000)):0,end);
        });
    }];
    pending=probe;
    [probe resume];
}
static void updateLatencyTimer(void){
    if(screensAsleep || !routed || !needsProbe()){
        [latencyTimer invalidate];latencyTimer=nil;
        return;
    }
    displayLatency(CACurrentMediaTime());
    if(latencyTimer)return;
    latencyTimer=[NSTimer timerWithTimeInterval:2 repeats:YES block:^(NSTimer *t){
        if(pop.visible && !settingsOpen){clockText();ageText();displayLatency(CACurrentMediaTime());}
        if(needsProbe())ping();
    }];
    latencyTimer.tolerance=0.2;
    [NSRunLoop.mainRunLoop addTimer:latencyTimer forMode:NSRunLoopCommonModes];
}
static NSURLSessionDataTask *requestJSON(NSURLSession *client,NSString *url,void (^callback)(NSDictionary *)){
    NSURL *target=[NSURL URLWithString:url];
    NSURLSessionDataTask *task=[client dataTaskWithURL:target completionHandler:^(NSData *data,NSURLResponse *r,NSError *err){
        BOOL ok=!err && data && [(NSHTTPURLResponse*)r statusCode]==200 && [r.URL.host isEqual:target.host];
        NSDictionary *result=ok?dictionary([NSJSONSerialization JSONObjectWithData:data options:0 error:nil]):@{};
        dispatch_async(dispatch_get_main_queue(),^{callback(result);});
    }];
    [task resume];return task;
}
static BOOL sameIPAddress(NSString *left,NSString *right){
    if(!left || !right)return NO;
    for(NSNumber *family in @[@(AF_INET),@(AF_INET6)]){
        unsigned char a[16],b[16];
        int af=family.intValue;
        if(inet_pton(af,left.UTF8String,a)==1 && inet_pton(af,right.UTF8String,b)==1)
            return memcmp(a,b,af==AF_INET?4:16)==0;
    }
    return NO;
}
static NSString *providerName(NSDictionary *response){
    return stringValue(dictionary(response[@"asn"])[@"org"])?:stringValue(dictionary(response[@"company"])[@"name"])
        ?:stringValue(response[@"company"])?:stringValue(response[@"asn"]);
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
    requestJSON(session, [@"https://api.ipapi.is/?q=" stringByAppendingString:expected],^(NSDictionary *d){
        providerLoading=NO;
        if(![address isEqual:expected]||![defaults boolForKey:@"NetworkInfo"]){loadProvider();return;}
        if(!sameIPAddress(stringValue(d[@"ip"]),expected)){providerIP=nil;isp.stringValue=@"Unavailable";updateIcon();return;}
        providerIP=expected;providerDate=NSDate.date;
        NSDictionary *asn=dictionary(d[@"asn"]), *company=dictionary(d[@"company"]);
        isp.stringValue=providerName(d)?:@"Unavailable";
        isp.toolTip=isp.stringValue;
        NSString *type=stringValue(company[@"type"])?:stringValue(asn[@"type"]);
        kind.stringValue=[d[@"is_datacenter"] isEqual:@YES]?@"Data center":[type.lowercaseString isEqual:@"isp"]?@"ISP":type.capitalizedString?:@"—";
        updateIcon();
    });
}
static void notifyChange(void){
    if(testing||![defaults boolForKey:@"Alerts"]||!previousIP||[previousIP isEqual:address])return;
    UNMutableNotificationContent *content=[UNMutableNotificationContent new];
    content.title=@"Ipi";content.body=@"Your public IP address changed.";
    [UNUserNotificationCenter.currentNotificationCenter addNotificationRequest:[UNNotificationRequest requestWithIdentifier:@"IPChange" content:content trigger:nil] withCompletionHandler:nil];
}
static BOOL matchesFamily(NSString *value,int family){
    unsigned char bytes[16];
    return value && inet_pton(family,value.UTF8String,bytes)==1;
}
static void displayPublicAddresses(void){
    NSString *v4=matchesFamily(address,AF_INET)?address:otherAddress;
    NSString *v6=matchesFamily(address,AF_INET6)?address:otherAddress;
    if(!matchesFamily(v4,AF_INET))v4=nil;
    if(!matchesFamily(v6,AF_INET6))v6=nil;
    ip.stringValue=v4?:@"—";ip.toolTip=v4;
    ip6.stringValue=v6.length>18?[NSString stringWithFormat:@"%@…%@",[v6 substringToIndex:9],[v6 substringFromIndex:v6.length-4]]:v6?:@"—";
    ip6.toolTip=v6;ip6.accessibilityValue=v6?:@"—";
    copyButton.enabled=v4!=nil && !stale;
    copy6.enabled=v6!=nil && !stale;
}
static void lookupOtherFamily(void){
    int family=matchesFamily(address,AF_INET)?AF_INET6:AF_INET;
    if(requestedFamily==family)return;
    requestedFamily=family;otherAddress=nil;
    if(testing)return;
    NSUInteger token=requestID;
    NSString *url=family==AF_INET?@"https://api.ipify.org?format=json":@"https://api6.ipify.org?format=json";
    requestJSON(lookupSession,url,^(NSDictionary *result){
        if(token!=requestID || requestedFamily!=family)return;
        NSString *candidate=stringValue(result[@"ip"]);
        otherAddress=matchesFamily(candidate,family)?candidate:nil;
        displayPublicAddresses();
    });
}
static void handleLookup(NSDictionary *d){
    NSString *value=stringValue(d[@"ip"]);
    unsigned char buf[16];
    if(!value||!(inet_pton(AF_INET,value.UTF8String,buf)||inet_pton(AF_INET6,value.UTF8String,buf))){
        address=nil;emit(4);return;
    }
    if(address && ![address isEqual:value])resetLatency();
    address=value;lastCheck=NSDate.date;stale=NO;geoDelayed=NO;
    if(syncIP && ![syncIP isEqual:value])resetZoneSync();
    notifyChange();previousIP=value;
    city=stringValue(d[@"city"]);zone=stringValue(d[@"timezone"]);
    syncTimeZone();
    countryCode=stringValue(d[@"country_code"]).uppercaseString;
    flag=countryFlag(countryCode);
    NSMutableArray *parts=[NSMutableArray array];
    if(city)[parts addObject:city];
    if(stringValue(d[@"country"]))[parts addObject:d[@"country"]];
    NSString *name=parts.count?[parts componentsJoinedByString:@", "]:@"Location unavailable";
    place.stringValue=flag.length?[NSString stringWithFormat:@"%@  %@",flag,name]:name;
    place.toolTip=[NSString stringWithFormat:@"Estimated location for %@",address];
    lookupOtherFamily();loadProvider();emit(3);
}
// Only a verified IP lookup or trace establishes connectivity.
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
        lastCheck=NSDate.date;stale=NO;lookupOtherFamily();emit(3);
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
static NSButton *refreshButton,*settingsAction;
static NSProgressIndicator *refreshSpinner,*settingsSpinner;
static BOOL updateLoading;
static NSProgressIndicator *spinnerInButton(NSButton *button,CGFloat x){
    NSProgressIndicator *spinner=[[NSProgressIndicator alloc]initWithFrame:NSMakeRect(x,7,14,14)];
    spinner.style=NSProgressIndicatorStyleSpinning;spinner.controlSize=NSControlSizeSmall;
    spinner.displayedWhenStopped=NO;[button addSubview:spinner];return spinner;
}
static void updateSpinners(void){
    if(loading)[refreshSpinner startAnimation:nil];else [refreshSpinner stopAnimation:nil];
    refreshButton.imagePosition=loading?NSNoImage:NSImageOnly;
    refreshButton.accessibilityLabel=loading?@"Checking…":@"Check again";
    BOOL busy=tab==3?updateLoading:loading;
    if(busy)[settingsSpinner startAnimation:nil];else [settingsSpinner stopAnimation:nil];
    settingsAction.enabled=!busy;
}
static void setLoading(BOOL busy){
    loading=busy;updateSpinners();ageText();
}
static void resetRequests(void){
    requestID++;retries=0;stale=geoDelayed=NO;setLoading(NO);
    [geoTask cancel];[traceTask cancel];geoTask=traceTask=nil;
}
static void check(void){
    if(testing)return;
    if(!routed){emit(1);return;}
    ping();
    if(loading)return;
    requestedFamily=0;otherAddress=nil;displayPublicAddresses();
    [lookupSession invalidateAndCancel];
    NSURLSessionConfiguration *config=NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.URLCache=nil;
    config.requestCachePolicy=NSURLRequestReloadIgnoringLocalCacheData;
    config.timeoutIntervalForRequest=12;config.timeoutIntervalForResource=16;
    lookupSession=[NSURLSession sessionWithConfiguration:config];
    NSUInteger token=++requestID;
    setLoading(YES);
    if(!address && current!=3)emit(2);
    __block BOOL geoDone=NO,traceDone=NO,started=NO;
    __block NSDictionary *fallback=nil;
    void (^startTrace)(void)=^{
        if(started || token!=requestID || !loading)return;
        started=YES;
        NSURL *url=[NSURL URLWithString:@"https://geo.wp-statistics.com/cdn-cgi/trace"];
        NSMutableURLRequest *req=[NSMutableURLRequest requestWithURL:url];
        req.timeoutInterval=6;
        traceTask=[lookupSession dataTaskWithRequest:req completionHandler:^(NSData *data,NSURLResponse *r,NSError *error){
            NSString *body=(!error && [r.URL.host isEqual:host] && [(NSHTTPURLResponse*)r statusCode]==200 && data.length<8192)?
                [[NSString alloc]initWithData:data encoding:NSUTF8StringEncoding]:nil;
            dispatch_async(dispatch_get_main_queue(),^{
                if(token!=requestID || !loading)return;
                traceDone=YES;fallback=traceFields(body);
                if(fallback || geoDone)applyTrace(fallback);
                if(geoDone){setLoading(NO);retryLater(token);}
            });
        }];
        [traceTask resume];
    };
    NSString *db=dbKeys[indexFor(@"Database",dbKeys)];
    NSString *url=[NSString stringWithFormat:@"https://%@/api/lookup?format=json&db=%@",host,db];
    geoTask=requestJSON(lookupSession,url,^(NSDictionary *d){
        if(token!=requestID)return;
        geoDone=YES;
        if(validAddress(stringValue(d[@"ip"]))){
            setLoading(NO);retries=0;
            [traceTask cancel];handleLookup(d);
        }else if(traceDone){
            setLoading(NO);
            if(!fallback)applyTrace(nil);
            retryLater(token);
        }else startTrace();
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,2500*NSEC_PER_MSEC),dispatch_get_main_queue(),startTrace);
}
// Path, tunnel and proxy changes often arrive in a burst during one VPN switch.
static void networkChanged(void){
    resetRequests();
    resetLatency();
    address=otherAddress=nil;requestedFamily=0;
    updateLocalDetails();
    emit(routed?2:1);
    if(!routed)return;
    NSUInteger generation=requestID;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,750*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        if(generation==requestID)check();
    });
}
static void configurationChanged(SCDynamicStoreRef store,CFArrayRef keys,void *context){
    networkChanged();
}
static void observeNetworkConfiguration(void){
    networkStore=SCDynamicStoreCreate(NULL,CFSTR("Ipi network changes"),configurationChanged,NULL);
    if(networkStore){
        NSArray *patterns=@[@"State:/Network/Global/(IPv4|IPv6|DNS|Proxies)",
                            @"State:/Network/(Service|Interface)/[^/]+/(IPv4|IPv6|PPP|IPSec|VPN|DNS|Proxies)"];
        SCDynamicStoreSetNotificationKeys(networkStore,NULL,(__bridge CFArrayRef)patterns);
        SCDynamicStoreSetDispatchQueue(networkStore,dispatch_get_main_queue());
    }
    NSNotificationCenter *workspace=NSWorkspace.sharedWorkspace.notificationCenter;
    [workspace addObserverForName:NSWorkspaceScreensDidSleepNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note){
        screensAsleep=YES;updateLatencyTimer();
    }];
    [workspace addObserverForName:NSWorkspaceScreensDidWakeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note){
        screensAsleep=NO;updateLatencyTimer();
    }];
    [workspace addObserverForName:NSWorkspaceDidWakeNotification
        object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note){networkChanged();}];
}
static void message(NSString *s){
    settingsMessage.stringValue=s;settingsMessage.toolTip=s;
}
static void updateCheck(void){
    if(testing || updateLoading)return;
    updateLoading=YES;updateSpinners();
    [defaults setObject:NSDate.date forKey:@"LastUpdateCheck"];
    [defaults setObject:@"Checking…" forKey:@"UpdateResult"];
    if(tab==3)message(@"Checking…");
    requestJSON(session,@"https://api.github.com/repos/veronalabs/ipi/releases/latest",^(NSDictionary *d){
        updateLoading=NO;updateSpinners();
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
    updateLatencyTimer();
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

- (void)details:(id)sender{showDetails();}
- (void)refresh:(id)sender{resetRequests();check();}
- (void)copyIP:(id)sender{
    NSString *text=sender==copyButton?ip.toolTip:ip6.toolTip;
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
    NSString *key=sender.tag==1?@"Layout":@"Database";
    [defaults setInteger:sender.indexOfSelectedItem forKey:key];
    if(sender.tag==1){updateIcon();updateLatencyTimer();}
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
    if([key isEqual:@"SyncTimeZone"]){
        resetZoneSync();
        if(on){syncTimeZone();if(!syncIP)check();}
    }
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
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:sender.tag==1?@"https://github.com/veronalabs/ipi":sender.tag==2?@"https://ipi.veronalabs.com":@"https://veronalabs.com"]];
}
@end
// Keep the hit area stable while the artwork brightens.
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
@interface PanelLabel : NSTextField @end
@implementation PanelLabel
- (void)setStringValue:(NSString *)value{
    BOOL wasMissing=[self.stringValue isEqual:@"—"];
    [super setStringValue:value];
    if([value isEqual:@"—"])self.textColor=NSColor.secondaryLabelColor;
    else if(wasMissing)self.textColor=NSColor.labelColor;
}
@end
static NSTextField *label(NSString *text,int x,int y,int w,int size,BOOL right){
    NSTextField *l=[[PanelLabel alloc]initWithFrame:NSZeroRect];
    l.editable=NO;l.selectable=NO;l.bordered=NO;l.drawsBackground=NO;l.stringValue=text;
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
    s.controlSize=NSControlSizeMini;[s sizeToFit];
    [s setFrameOrigin:NSMakePoint(294-NSWidth(s.frame),y+(22-NSHeight(s.frame))/2)];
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
static void tooltip(NSString *text,int x,int y){
    NSImageView *hint=[NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:@"info.circle" accessibilityDescription:text]];
    hint.frame=NSMakeRect(x,y,15,15);hint.contentTintColor=NSColor.secondaryLabelColor;
    hint.toolTip=text;[view addSubview:hint];
}
static void primary(NSString *text,SEL action,int y){
    NSButton *b=button(nil,text,action,18,y,276);
    b.wantsLayer=YES;b.layer.cornerRadius=9;b.layer.backgroundColor=mint().CGColor;
    settingsAction=b;settingsSpinner=spinnerInButton(b,15);updateSpinners();
    b.contentTintColor=NSColor.blackColor;b.appearance=[NSAppearance appearanceNamed:NSAppearanceNameAqua];
}
static void showSettings(BOOL visible){
    settingsOpen=visible;mainView.hidden=visible;
    updateLatencyTimer();
    [settingsSpinner stopAnimation:nil];settingsSpinner=nil;settingsAction=nil;
    [prefs removeFromSuperview];settingsMessage=nil;
    int height=visible?((int[]){273,216,306,408})[tab]:(details.hidden?408:458);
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
        setting(@"Notify on IP change",@"Alerts",131);
        setting(@"Sync Mac time zone with IP",@"SyncTimeZone",170);
        tooltip(@"macOS may ask for administrator approval.",189,173);
        settingsMessage=center(syncStatus?:@"",201,11);
    }else if(tab==1){
        picker(@"Menu bar layout",layouts,@"Layout",1,94);
        setting(@"Show status dot",@"Dot",132);
    }else if(tab==2){
        picker(@"Geo IP database",databases,@"Database",2,95);
        tooltip(@"Location via geo.wp-statistics.com",121,100);
        primary(@"Test selected database",@selector(test:),132);
        settingsMessage=center(address?place.stringValue:@"",171,12);
        divider(199);
        setting(@"ISP and network type",@"NetworkInfo",216);
        tooltip(@"Optional lookup via ipapi.is. This service will see your public IP address.",151,219);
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
static void setMoreTitle(BOOL expanded){
    NSColor *color=NSColor.secondaryLabelColor;
    NSMutableAttributedString *title=[[NSMutableAttributedString alloc]initWithString:@"More info  " attributes:@{
        NSFontAttributeName:moreButton.font,NSForegroundColorAttributeName:color}];
    NSImage *symbol=[NSImage imageWithSystemSymbolName:expanded?@"chevron.up.circle":@"chevron.down.circle" accessibilityDescription:nil];
    symbol=[symbol imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[color]]];
    NSTextAttachment *attachment=[NSTextAttachment new];
    attachment.image=symbol;attachment.bounds=NSMakeRect(0,-2,13,13);
    [title appendAttributedString:[NSAttributedString attributedStringWithAttachment:attachment]];
    moreButton.attributedTitle=title;
    moreButton.accessibilityLabel=@"More info";
    [moreButton setAccessibilityExpanded:expanded];
}
static void showDetails(void){
    BOOL expand=details.hidden;
    details.hidden=!expand;
    setMoreTitle(expand);
    [footer setFrameOrigin:NSMakePoint(0,expand?409:359)];
    showSettings(NO);
    updateLocalDetails();
}
static void mainPanel(void){
    root=[[Sheet alloc]initWithFrame:NSMakeRect(0,0,312,408)];
    root.frameOrigin=NSMakePoint(0,11);
    root.appearance=[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    mainView=[[Sheet alloc]initWithFrame:root.bounds];view=mainView;[root addSubview:view];
    [bubble addSubview:root];
    dot=[[NSView alloc]initWithFrame:NSMakeRect(19,22,9,9)];dot.wantsLayer=YES;dot.layer.cornerRadius=4.5;[view addSubview:dot];
    state=label(@"Checking…",34,16,112,15,NO);state.font=[NSFont boldSystemFontOfSize:15];
    match=label(@"",143,18,152,12,YES);match.textColor=NSColor.secondaryLabelColor;
    matchIcon=[NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:@"checkmark.circle.fill" accessibilityDescription:nil]];
    matchIcon.contentTintColor=mint();matchIcon.hidden=YES;[view addSubview:matchIcon];
    caption(@"Public IPv4",17,56,80);
    ip=label(@"—",80,52,182,18,YES);
    copyButton=button(@"doc.on.doc",@"",@selector(copyIP:),263,49,38);copyButton.toolTip=@"Copy public IPv4";copyButton.accessibilityLabel=copyButton.toolTip;
    ip.font=[NSFont monospacedSystemFontOfSize:17 weight:NSFontWeightSemibold];
    caption(@"Public IPv6",17,80,100);
    copy6=button(@"doc.on.doc",@"",@selector(copyIP:),263,75,38);copy6.toolTip=@"Copy public IPv6";copy6.accessibilityLabel=copy6.toolTip;
    for(NSButton *copy in @[copyButton,copy6]){
        copy.image=[copy.image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:10 weight:NSFontWeightRegular]];
        copy.imageScaling=NSImageScaleNone;copy.contentTintColor=NSColor.secondaryLabelColor;
    }
    ip6=label(@"—",98,80,164,13,YES);ip6.font=[NSFont monospacedSystemFontOfSize:13 weight:NSFontWeightRegular];
    place=label(@"Looking up location…",17,104,278,14,NO);place.textColor=[NSColor colorWithWhite:.86 alpha:1];
    divider(135);
    zoneLabel=row(@"Time zone",148);localTime=row(@"Local time",176);macZone=row(@"Mac time zone",204);
    divider(233);
    isp=row(@"ISP / host",246);kind=row(@"Network type",274);
    latency=row(@"Latency",300);
    latency.toolTip=@"HTTPS response time from geo.wp-statistics.com, including connection setup when needed";
    moreButton=button(nil,@"More info",@selector(details:),106,325,100);
    moreButton.alignment=NSTextAlignmentCenter;
    moreButton.font=[NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    setMoreTitle(NO);
    details=[[Sheet alloc]initWithFrame:NSMakeRect(0,359,312,48)];
    [mainView addSubview:details];details.hidden=YES;view=details;
    caption(@"Local IP",24,0,126);caption(@"Interface",172,0,116);
    localAddressLabel=label(@"—",24,19,126,13,NO);
    interfaceLabel=label(@"—",172,19,123,13,NO);
    NSBox *separator=[[NSBox alloc]initWithFrame:NSMakeRect(156,2,1,36)];
    separator.boxType=NSBoxSeparator;[details addSubview:separator];
    footer=[[Sheet alloc]initWithFrame:NSMakeRect(0,359,312,49)];
    [mainView addSubview:footer];view=footer;
    divider(0);
    refreshButton=button(@"arrow.clockwise",@"",@selector(refresh:),10,10,32);
    refreshButton.toolTip=@"Check again";
    refreshSpinner=spinnerInButton(refreshButton,9);
    feedback=label(@"",46,16,200,12,NO);feedback.textColor=NSColor.secondaryLabelColor;
    NSButton *gear=button(@"gearshape",@"",@selector(settings:),262,10,40);gear.toolTip=@"Settings";gear.accessibilityLabel=gear.toolTip;view=mainView;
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
        updateLatencyTimer();
        state.stringValue=@[@"",@"Offline",@"Checking…",@"Online",@"Unverified"][s];
        dot.layer.backgroundColor=statusColor().CGColor;
        displayPublicAddresses();
        if(!address){
            zone=city=flag=countryCode=nil;
            place.stringValue=s==1?@"No network connection":s==2?@"Looking up location…":@"HTTPS checks unavailable";
            isp.stringValue=kind.stringValue=@"—";
            providerIP=nil;
        }
        if(tab==2 && settingsOpen)message(geoDelayed?@"Database delayed · retrying":place.stringValue);
        clockText();if(stale)showZoneStatus(@"Last known location",NO);ageText();updateIcon();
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
    NSCAssert(([providerName(@{@"company":@"Linode",@"asn":@"AS63949 Akamai"}) isEqual:@"Linode"]),@"text ISP response");
    NSCAssert([providerName(@{@"asn":@{@"org":@"Example ISP"}}) isEqual:@"Example ISP"],@"structured ISP response");
    NSCAssert(sameIPAddress(@"2001:0db8::1",@"2001:db8::1") && !sameIPAddress(@"2001:db8::1",@"192.0.2.1"),@"compare provider address");
    NSCAssert([kind.textColor isEqual:NSColor.secondaryLabelColor],@"gray missing network type");
    alignPanel();
    for(NSNumber *x in @[@340,@840,@985]){
        CGFloat tip;
        NSRect buttonRect=NSMakeRect(x.doubleValue,876,63,24);
        NSRect panelRect=anchoredFrame(buttonRect,NSMakeRect(0,0,1080,900),NSMakeSize(312,408),&tip);
        NSCAssert(fabs(panelRect.origin.x+tip-NSMidX(buttonRect))<0.01,@"arrow aligned");
    }
    handleLookup(@{@"ip":@"203.0.113.42",@"city":@"Tallinn",@"country":@"Estonia",@"country_code":@"EE",@"timezone":@"Europe/Tallinn"});
    lastLatency=latency.stringValue=@"24 ms";latencyTime=CACurrentMediaTime();isp.stringValue=@"Telia Eesti";kind.stringValue=@"ISP";
    ipi_display(ipi_next());
    NSCAssert([flag isEqual:@"🇪🇪"] && [localTime.stringValue hasPrefix:@"Tallinn"],@"city/flag");
    otherAddress=@"2001:db8::42";displayPublicAddresses();
    NSCAssert([ip.toolTip isEqual:address] && [ip6.toolTip isEqual:otherAddress] && copy6.enabled,@"both address families");
    otherAddress=@"2001:0db8:0042::1234";displayPublicAddresses();
    NSCAssert([ip6.stringValue isEqual:@"2001:0db8…1234"] && [ip6.toolTip isEqual:otherAddress],@"compact IPv6 with full value available");
    [moreButton performClick:nil];
    NSCAssert(!details.hidden && !mainView.hidden && root.frame.size.height==458 && footer.frame.origin.y>=NSMaxY(details.frame),@"details expand inline");
    [moreButton performClick:nil];
    NSCAssert(details.hidden && root.frame.size.height==408,@"details collapse");
    showSettings(NO);
    setLoading(YES);
    NSCAssert(!feedback.stringValue.length && !refreshSpinner.hidden,@"one refresh indicator");
    snapshot(@"checking.png");
    setLoading(NO);
    NSCAssert([feedback.stringValue isEqual:@"Just now"],@"restore check age");
    NSCAssert(refreshButton.imagePosition==NSImageOnly && !refreshButton.title.length,@"icon-only refresh");
    snapshot(@"network.png");
    handleLookup(@{@"ip":@"128.32.0.1",@"city":@"Berkeley",@"country":@"United States",@"country_code":@"US",@"timezone":@"America/Los_Angeles"});
    ipi_display(ipi_next());
    macZone.stringValue=zone;showZoneStatus(@"Time zones match",YES);
    NSCAssert(!matchIcon.hidden,@"matched zones show a check");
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
        if(tab==0){
            NSSwitch *toggle=nil;
            for(NSView *v in prefs.subviews)if([v.identifier isEqual:@"SyncTimeZone"])toggle=(NSSwitch*)v;
            NSCAssert(toggle && !toggle.state && !syncIP,@"sync defaults off");
            toggle.state=NSControlStateValueOn;[controller change:toggle];
            NSCAssert([syncIP isEqual:address],@"enabling considers the current IP");
            applyTrace(@{@"ip":@"203.0.113.43"});
            NSCAssert(!syncIP,@"trace waits for a verified zone");
            handleLookup(@{@"ip":@"203.0.113.43",@"timezone":@"invalid/zone"});
            NSCAssert(!syncIP,@"invalid zone skipped");
            handleLookup(@{@"ip":@"203.0.113.43",@"timezone":@"Europe/Tallinn"});
            NSCAssert([syncIP isEqual:address],@"full lookup after trace triggers sync");
            toggle.state=NSControlStateValueOff;[controller change:toggle];
            handleLookup(@{@"ip":@"203.0.113.42",@"city":@"Tallinn",@"country_code":@"EE",@"timezone":@"Europe/Tallinn"});
            NSCAssert(!syncIP,@"disabled switch skips sync");
            while(events.count)ipi_display(ipi_next());
        }
        if(tab==2){
            setLoading(YES);NSCAssert(!settingsAction.enabled && !settingsSpinner.hidden,@"database check shows progress");
            setLoading(NO);NSCAssert(settingsAction.enabled,@"database button restored");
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
        NSCAssert(!settingsOpen&&!mainView.hidden&&root.frame.size.height==408,@"settings dismissed");
    }
    showSettings(NO);
    for(int i=0;i<layouts.count;i++){
        [defaults setInteger:i forKey:@"Layout"];updateIcon();
        CGFloat width=item.button.image.size.width;
        NSCAssert(width>10,@"status image");
        NSCAssert(needsProbe()==(i!=2 && i!=6 && i!=7),@"background sampling follows layout");
        for(NSString *value in @[@"1 ms",@"951 ms",@"1040 ms",@"—"]){
            lastLatency=latency.stringValue=value;updateIcon();
            NSCAssert(item.button.image.size.width==width,@"latency must not move menu items");
        }
    }
    routed=YES;
    [defaults setInteger:5 forKey:@"Layout"];updateLatencyTimer();
    NSCAssert(latencyTimer.valid,@"visible menu latency starts timer");
    recordLatency(419,100);
    CGFloat menuWidth=item.button.image.size.width;
    NSData *liveImage=item.button.image.TIFFRepresentation;
    recordLatency(0,104);
    NSCAssert([liveImage isEqual:item.button.image.TIFFRepresentation],@"cached latency keeps full contrast");
    NSCAssert([latency.stringValue isEqual:@"419 ms · 4 s ago"] && [item.button.toolTip hasSuffix:@"419 ms (last measured)"],@"identify cached reading");
    NSCAssert(item.button.image.size.width==menuWidth,@"cached reading keeps menu width");
    recordLatency(419,105);
    NSCAssert([latency.stringValue isEqual:@"419 ms"],@"identical success resets age");
    recordLatency(0,114);
    NSCAssert([latency.stringValue isEqual:@"419 ms · 9 s ago"],@"retain recent reading");
    recordLatency(0,115);
    recordLatency(0,230);
    NSCAssert([latency.stringValue isEqual:@"419 ms · 2 min ago"] && item.button.image.size.width==menuWidth,@"keep last reading through extended failures");
    recordLatency(21,231);
    NSCAssert([latency.stringValue isEqual:@"21 ms"] && [item.button.toolTip hasSuffix:@"21 ms"],@"successful probe restores live display");
    resetLatency();
    NSCAssert(!lastLatency && [latency.stringValue isEqual:@"Measuring…"],@"new network starts fresh");
    recordLatency(0,232);
    NSCAssert([latency.stringValue isEqual:@"Retrying…"],@"no measurement on new network");
    screensAsleep=YES;updateLatencyTimer();
    NSCAssert(!latencyTimer,@"screen sleep pauses sampling");
    screensAsleep=NO;updateLatencyTimer();
    NSCAssert(latencyTimer.valid,@"screen wake resumes sampling");
    routed=NO;updateLatencyTimer();
    NSCAssert(!latencyTimer,@"offline pauses sampling");
    // A check without a route would enqueue an offline event.
    NSUInteger pending=events.count;
    testing=NO;
    [controller openPanel:NO];dismissPanel();
    [controller openPanel:YES];dismissPanel();
    testing=YES;showSettings(NO);
    NSCAssert(events.count==pending && !loading && !probe,@"opening panels must not refresh");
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
    [defaults registerDefaults:@{@"Layout":@5,@"Dot":@YES,@"Database":@0}];
    layouts=@[@"Stacked",@"Inline",@"Flag only",@"Latency only",@"Provider",@"Flag + ping",@"IP",@"Time zone"];
    databases=@[@"IP2Location",@"MaxMind",@"DB-IP"];
    dbKeys=@[@"ip2location",@"maxmind",@"dbip"];
    events=[NSMutableArray new];controller=[Controller new];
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
        routed=nw_path_get_status(path)==nw_path_status_satisfied;
        __block NSString *iface=nil;
        interfaceType=nil;
        nw_path_enumerate_interfaces(path,^bool(nw_interface_t i){
            nw_interface_type_t type=nw_interface_get_type(i);
            if(!nw_path_uses_interface_type(path,type))return true;
            iface=@(nw_interface_get_name(i));
            if(type==nw_interface_type_wifi)interfaceType=@"Wi-Fi";
            if(type==nw_interface_type_wired)interfaceType=@"Ethernet";
            if(type==nw_interface_type_cellular)interfaceType=@"Cellular";
            return false;
        });
        activeInterface=routed?iface:nil;
        networkChanged();
    });
    observeNetworkConfiguration();
    nw_path_monitor_start(monitor);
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
