// Bravely Emerald for iPhone: a full-screen WKWebView running the web build (tools/web) from the app bundle.
// - bravely://app/... serves the bundle's www/ folder (WKURLSchemeHandler), so game.wasm and game.data load
//   with the right types and no web server.
// - Saves and settings are mirrored to Documents/userdata (shown in the Files app): the page posts them to
//   the "save" handler, and on launch they are handed back to the page before it starts (window.__nativeFiles).
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>

static NSString *UserdataDir(void)
{
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [docs stringByAppendingPathComponent:@"userdata"];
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

@interface GameController : UIViewController <WKScriptMessageHandler>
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
    [self.view addSubview:_web];
    // dpr=2: the game draws at 2x the screen's points (the phone's own 3x makes every effect pass much heavier)
    [_web loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:@"bravely://app/index.html?dpr=2"]]];
}

// {"path": "saves/pokeemerald.sav", "data": "<base64>"} from the page: written under Documents/userdata.
- (void)userContentController:(WKUserContentController *)controller didReceiveScriptMessage:(WKScriptMessage *)message
{
    NSDictionary *body = [message.body isKindOfClass:[NSDictionary class]] ? message.body : nil;
    NSString *rel = body[@"path"], *b64 = body[@"data"];
    if (![rel isKindOfClass:[NSString class]] || ![b64 isKindOfClass:[NSString class]] || [rel containsString:@".."] || [rel hasPrefix:@"/"])
        return;
    NSData *data = [[NSData alloc] initWithBase64EncodedString:b64 options:0];
    NSString *full = [UserdataDir() stringByAppendingPathComponent:rel];
    [[NSFileManager defaultManager] createDirectoryAtPath:full.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    [data writeToFile:full atomically:YES];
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
@end

int main(int argc, char *argv[])
{
    @autoreleasepool
    {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
    }
}
