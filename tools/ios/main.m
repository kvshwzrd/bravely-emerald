// Bravely Emerald for iPhone: a full-screen WKWebView running the web build (tools/web) from the app bundle.
// - bravely://app/... serves the bundle's www/ folder (WKURLSchemeHandler), so game.wasm and game.data load
//   with the right types and no web server.
// - Saves and settings are mirrored to Documents/userdata (shown in the Files app): the page posts them to
//   the "save" handler, and on launch they are handed back to the page before it starts (window.__nativeFiles).
// - Crash reports, for a phone where the system's crash logs are out of reach (LiveContainer): the app's own
//   crashes (exceptions and signals) are written to Documents/last-crash.txt as they happen, and a killed web
//   content process (the game runs there) is noted with the end of the session log. The next launch offers the
//   report (Copy / Share); a three-finger long press shares the session log and the reports at any time.
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <AVFoundation/AVFoundation.h>
#import <execinfo.h>
#import <fcntl.h>
#import <mach-o/dyld.h>
#import <signal.h>
#import <unistd.h>

static NSString *DocsDir(void)
{
    return NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
}

static NSString *UserdataDir(void)
{
    return [DocsDir() stringByAppendingPathComponent:@"userdata"];
}

// ---- Crash capture ----
static char gCrashPath[1024], gHeader[512];
static FILE *gLog;   // Documents/log.txt: this session's log (the app's notes and the page's messages)

static void LogLine(NSString *line)
{
    if (gLog == NULL)
        return;
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = @"HH:mm:ss.SSS";
    fprintf(gLog, "%s %s\n", [f stringFromDate:[NSDate date]].UTF8String, line.UTF8String);
    fflush(gLog);
}

static void WriteAll(int fd, const char *s)
{
    size_t n = strlen(s);
    while (n > 0)
    {
        ssize_t w = write(fd, s, n);
        if (w <= 0)
            return;
        s += w;
        n -= (size_t)w;
    }
}

// Signal handler: only async-signal-safe calls (open, write, backtrace_symbols_fd), then the default action.
static void OnSignal(int sig)
{
    int fd = open(gCrashPath, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd >= 0)
    {
        const char *name = sig == SIGSEGV ? "SIGSEGV" : sig == SIGBUS ? "SIGBUS" : sig == SIGILL ? "SIGILL"
                         : sig == SIGABRT ? "SIGABRT" : sig == SIGFPE ? "SIGFPE" : sig == SIGTRAP ? "SIGTRAP" : "signal";
        WriteAll(fd, "The app crashed: ");
        WriteAll(fd, name);
        WriteAll(fd, "\n");
        WriteAll(fd, gHeader);
        void *frames[64];
        int n = backtrace(frames, 64);
        backtrace_symbols_fd(frames, n, fd);
        close(fd);
    }
    signal(sig, SIG_DFL);
    raise(sig);
}

static void OnException(NSException *e)
{
    NSString *text = [NSString stringWithFormat:@"The app crashed: %@\n%@\n%s%@\n", e.name, e.reason, gHeader,
                      [e.callStackSymbols componentsJoinedByString:@"\n"]];
    [text writeToFile:@(gCrashPath) atomically:NO encoding:NSUTF8StringEncoding error:nil];
}

static void InstallCrashCapture(void)
{
    NSString *docs = DocsDir();
    snprintf(gCrashPath, sizeof(gCrashPath), "%s", [docs stringByAppendingPathComponent:@"last-crash.txt"].fileSystemRepresentation);
    NSDictionary *info = NSBundle.mainBundle.infoDictionary;
    // the slide turns the addresses in a report back into functions (llvm-symbolizer on the PC)
    snprintf(gHeader, sizeof(gHeader), "Version %s (%s), iOS %s, %s, slide 0x%lx\n",
             [info[@"CFBundleShortVersionString"] UTF8String], [info[@"CFBundleVersion"] UTF8String],
             UIDevice.currentDevice.systemVersion.UTF8String, UIDevice.currentDevice.model.UTF8String,
             (unsigned long)_dyld_get_image_vmaddr_slide(0));
    NSString *logPath = [docs stringByAppendingPathComponent:@"log.txt"];
    gLog = fopen(logPath.fileSystemRepresentation, "w");
    LogLine([NSString stringWithFormat:@"launch: %s", gHeader]);
    NSSetUncaughtExceptionHandler(OnException);
    int sigs[] = { SIGSEGV, SIGBUS, SIGILL, SIGABRT, SIGFPE, SIGTRAP };
    for (size_t i = 0; i < sizeof(sigs) / sizeof(sigs[0]); i++)
        signal(sigs[i], OnSignal);
}

static NSString *LogTail(NSUInteger lines)
{
    NSString *log = [NSString stringWithContentsOfFile:[DocsDir() stringByAppendingPathComponent:@"log.txt"] encoding:NSUTF8StringEncoding error:nil] ?: @"";
    NSArray *all = [log componentsSeparatedByString:@"\n"];
    NSUInteger from = all.count > lines ? all.count - lines : 0;
    return [[all subarrayWithRange:NSMakeRange(from, all.count - from)] componentsJoinedByString:@"\n"];
}

@interface BundleScheme : NSObject <WKURLSchemeHandler>
@end

@implementation BundleScheme
- (void)webView:(WKWebView *)webView startURLSchemeTask:(id<WKURLSchemeTask>)task
{
    NSString *path = task.request.URL.path;
    if (path.length <= 1)
        path = @"/index.html";
    NSString *www = [[NSBundle mainBundle].resourcePath stringByAppendingPathComponent:@"www"];
    NSString *file = [[www stringByAppendingPathComponent:path] stringByStandardizingPath];
    NSData *data = [file hasPrefix:www] ? [NSData dataWithContentsOfFile:file options:NSDataReadingMappedIfSafe error:nil] : nil;
    if (data == nil)
    {
        [task didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorFileDoesNotExist userInfo:nil]];
        return;
    }
    NSDictionary *types = @{ @"html": @"text/html", @"js": @"text/javascript", @"wasm": @"application/wasm",
                             @"data": @"application/octet-stream" };
    NSString *type = types[file.pathExtension] ?: @"application/octet-stream";
    NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:task.request.URL statusCode:200 HTTPVersion:@"HTTP/1.1"
        headerFields:@{ @"Content-Type": type, @"Content-Length": [NSString stringWithFormat:@"%lu", (unsigned long)data.length] }];
    [task didReceiveResponse:response];
    [task didReceiveData:data];
    [task didFinish];
}

- (void)webView:(WKWebView *)webView stopURLSchemeTask:(id<WKURLSchemeTask>)task
{
}
@end

@interface GameController : UIViewController <WKScriptMessageHandler, WKNavigationDelegate>
- (void)resumeAudio;
- (WKWebView *)webView;
@end

@implementation GameController
{
    WKWebView *_web;
}

// The saved files as JSON {"saves/pokeemerald.sav": "<base64>", ...}, for the page to restore before it starts.
- (NSString *)nativeFilesScript
{
    NSMutableDictionary *files = [NSMutableDictionary dictionary];
    NSString *dir = UserdataDir();
    for (NSString *rel in [[NSFileManager defaultManager] enumeratorAtPath:dir])
    {
        BOOL isDir = NO;
        NSString *full = [dir stringByAppendingPathComponent:rel];
        if ([[NSFileManager defaultManager] fileExistsAtPath:full isDirectory:&isDir] && !isDir)
        {
            NSData *data = [NSData dataWithContentsOfFile:full];
            if (data != nil && data.length < 4 * 1024 * 1024)
                files[rel] = [data base64EncodedStringWithOptions:0];
        }
    }
    NSData *json = [NSJSONSerialization dataWithJSONObject:files options:0 error:nil];
    return [NSString stringWithFormat:@"window.__nativeFiles = %@;", [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding]];
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;

    WKWebViewConfiguration *config = [WKWebViewConfiguration new];
    [config setURLSchemeHandler:[BundleScheme new] forURLScheme:@"bravely"];
    config.allowsInlineMediaPlayback = YES;
    config.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeNone;   // music without a first tap
    [config.userContentController addScriptMessageHandler:self name:@"save"];
    [config.userContentController addScriptMessageHandler:self name:@"log"];
    [config.userContentController addScriptMessageHandler:self name:@"wake"];
    // app active again: the notification also arrives where scene callbacks may not (a guest app in LiveContainer)
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(resumeAudio)
                                                 name:UIApplicationDidBecomeActiveNotification object:nil];
    [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:[self nativeFilesScript]
        injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:YES]];

    _web = [[WKWebView alloc] initWithFrame:self.view.bounds configuration:config];
    _web.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _web.opaque = NO;
    _web.backgroundColor = UIColor.blackColor;
    _web.scrollView.scrollEnabled = NO;
    _web.scrollView.bounces = NO;
    _web.scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    // Safari's Web Inspector can attach (iOS 16.4+, Develop menu on a Mac). Checked by selector: @available
    // needs compiler-rt, which a plain LLVM for Windows does not ship.
    if ([_web respondsToSelector:@selector(setInspectable:)])
        [_web setValue:@YES forKey:@"inspectable"];
    _web.navigationDelegate = self;
    [self.view addSubview:_web];
    // three fingers held for a second: share the session log and the crash reports
    UILongPressGestureRecognizer *press = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(shareLogs:)];
    press.numberOfTouchesRequired = 3;
    press.minimumPressDuration = 1.0;
    press.cancelsTouchesInView = NO;
    [self.view addGestureRecognizer:press];
    // dpr=2: the game draws at 2x the screen's points (the phone's own 3x makes every effect pass much heavier)
    [_web loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:@"bravely://app/index.html?dpr=2"]]];
}

// {"path": "saves/pokeemerald.sav", "data": "<base64>"} from the page: written under Documents/userdata.
- (void)userContentController:(WKUserContentController *)controller didReceiveScriptMessage:(WKScriptMessage *)message
{
    if ([message.name isEqualToString:@"wake"])   // the page noticed it was frozen (back from the background)
    {
        [self activateAudioSession:@"page woke"];
        return;
    }
    if ([message.name isEqualToString:@"log"])
    {
        LogLine([NSString stringWithFormat:@"page: %@", message.body]);
        return;
    }
    NSDictionary *body = [message.body isKindOfClass:[NSDictionary class]] ? message.body : nil;
    NSString *rel = body[@"path"], *b64 = body[@"data"];
    if (![rel isKindOfClass:[NSString class]] || ![b64 isKindOfClass:[NSString class]] || [rel containsString:@".."] || [rel hasPrefix:@"/"])
        return;
    NSData *data = [[NSData alloc] initWithBase64EncodedString:b64 options:0];
    NSString *full = [UserdataDir() stringByAppendingPathComponent:rel];
    [[NSFileManager defaultManager] createDirectoryAtPath:full.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    [data writeToFile:full atomically:YES];
}

- (WKWebView *)webView
{
    return _web;
}

// Back from the background: iOS left the page's audio context suspended (the page resumes it, see index.html).
- (void)resumeAudio
{
    [self activateAudioSession:@"app active"];
    [_web evaluateJavaScript:@"window.__audioReturned && window.__audioReturned('app active')" completionHandler:nil];
}

// Back from the background iOS may not hand the audio back to the app; take it again. The category is left as it
// is (silent mode keeps muting the game, as wanted).
- (void)activateAudioSession:(NSString *)why
{
    NSError *error = nil;
    BOOL ok = [[AVAudioSession sharedInstance] setActive:YES error:&error];
    LogLine([NSString stringWithFormat:@"[audio] session activate (%@): %@", why, ok ? @"ok" : error.localizedDescription]);
}

// The game runs in WebKit's web content process; iOS may stop it (mostly for memory). Note it and start again.
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)webView
{
    LogLine(@"web content process terminated");
    NSString *text = [NSString stringWithFormat:@"The game's web process was stopped by iOS (most often: out of memory).\n%s\nLast lines of the session log:\n%@\n",
                      gHeader, LogTail(80)];
    [text writeToFile:@(gCrashPath) atomically:YES encoding:NSUTF8StringEncoding error:nil];
    [self offerCrashReport];
    [webView reload];
}

- (void)webView:(WKWebView *)webView didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error
{
    LogLine([NSString stringWithFormat:@"page load failed: %@", error]);
}

- (void)webView:(WKWebView *)webView didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error
{
    LogLine([NSString stringWithFormat:@"page failed: %@", error]);
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    [self offerCrashReport];
}

// A report from the last run (or from a web process that just stopped): kept as crash-<time>.txt and offered.
- (void)offerCrashReport
{
    NSString *report = [NSString stringWithContentsOfFile:@(gCrashPath) encoding:NSUTF8StringEncoding error:nil];
    if (report.length == 0 || self.presentedViewController != nil)
        return;
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = @"yyyyMMdd-HHmmss";
    NSString *kept = [DocsDir() stringByAppendingPathComponent:[NSString stringWithFormat:@"crash-%@.txt", [f stringFromDate:[NSDate date]]]];
    [[NSFileManager defaultManager] moveItemAtPath:@(gCrashPath) toPath:kept error:nil];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Bravely Emerald crashed"
        message:@"A crash report was saved. Copy or share it to get it fixed." preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Copy" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        UIPasteboard.generalPasteboard.string = report;
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Share" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self shareItems:@[ [NSURL fileURLWithPath:kept] ]];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Close" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)shareLogs:(UILongPressGestureRecognizer *)press
{
    if (press.state != UIGestureRecognizerStateBegan || self.presentedViewController != nil)
        return;
    NSMutableArray *items = [NSMutableArray array];
    for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:DocsDir() error:nil])
        if ([name isEqualToString:@"log.txt"] || ([name hasPrefix:@"crash-"] && [name hasSuffix:@".txt"]))
            [items addObject:[NSURL fileURLWithPath:[DocsDir() stringByAppendingPathComponent:name]]];
    if (items.count > 0)
        [self shareItems:items];
}

- (void)shareItems:(NSArray *)items
{
    UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:items applicationActivities:nil];
    share.popoverPresentationController.sourceView = self.view;   // iPad
    share.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
    [self presentViewController:share animated:YES completion:nil];
}

- (BOOL)prefersStatusBarHidden { return YES; }
- (BOOL)prefersHomeIndicatorAutoHidden { return YES; }
- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures { return UIRectEdgeAll; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskLandscape; }
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (strong, nonatomic) UIWindow *window;
@end

@implementation AppDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options
{
    return YES;   // the window comes from SceneDelegate (UIApplicationSceneManifest in Info.plist)
}
@end

// Scene life cycle: apps built with recent SDKs must use it, an app without it does not launch.
@interface SceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (strong, nonatomic) UIWindow *window;
@end

@implementation SceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options
{
    if (![scene isKindOfClass:[UIWindowScene class]])
        return;
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController = [GameController new];
    [self.window makeKeyAndVisible];
}

// Going to the background: the page reopens its audio when the app comes back (WebKit may not tell it).
- (void)sceneDidEnterBackground:(UIScene *)scene
{
    [((GameController *)self.window.rootViewController).webView evaluateJavaScript:@"window.__wentAway && window.__wentAway()" completionHandler:nil];
}

- (void)sceneDidBecomeActive:(UIScene *)scene
{
    [(GameController *)self.window.rootViewController resumeAudio];
    // once more a moment later: the audio session is not always free again at the very moment of activation
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [(GameController *)self.window.rootViewController resumeAudio];
    });
}
@end

int main(int argc, char *argv[])
{
    @autoreleasepool
    {
        InstallCrashCapture();
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
    }
}
