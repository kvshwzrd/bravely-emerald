// Web/iOS platform glue: the game thread becomes a fiber, frames are paced by requestAnimationFrame,
// userdata/ lives in IndexedDB (mounted and synced by pre.js).
#include <emscripten.h>
#include <emscripten/fiber.h>
#include <SDL2/SDL.h>
#include <stdio.h>
#include <sys/stat.h>

static emscripten_fiber_t sMain, sGame;
static char sMainAsync[1024 * 1024], sGameAsync[1024 * 1024];
static char sGameStack[4 * 1024 * 1024] __attribute__((aligned(16)));
static int (*sFn)(void *);
static int sStarted, sDone;

static void GameEntry(void *arg)
{
    (void)arg;
    sFn(NULL);
    sDone = 1;
    emscripten_fiber_swap(&sGame, &sMain);
}

SDL_Thread *WebGame_Start(int (*fn)(void *))
{
    sFn = fn;
    emscripten_fiber_init_from_current_context(&sMain, sMainAsync, sizeof(sMainAsync));
    emscripten_fiber_init(&sGame, GameEntry, NULL, sGameStack, sizeof(sGameStack), sGameAsync, sizeof(sGameAsync));
    sStarted = 1;
    return (SDL_Thread *)1;
}

// Runs the game until its next VBlankIntrWait.
int WebGame_Step(void)
{
    if (sStarted && !sDone)
        emscripten_fiber_swap(&sMain, &sGame);
    return 0;
}

void WebGame_Yield(void)
{
    emscripten_fiber_swap(&sGame, &sMain);
}

// A hidden page gets no animation frames: a timer keeps the game going (and testable) there.
EM_ASYNC_JS(void, web_raf, (void), {
    await new Promise(r => document.hidden ? setTimeout(r, 16) : requestAnimationFrame(r));
});

static double sLastWait;

// One presented frame per display refresh, at most 60 per second (120 Hz screens skip every other).
void Web_FrameWait(void)
{
    double now;
    // swap interval 2 is the game's 30 FPS mode: two game steps per shown frame
    const double minMs = SDL_GL_GetSwapInterval() >= 2 ? 30.0 : 14.0;
    do
    {
        web_raf();
        now = emscripten_get_now();
    } while (sLastWait != 0 && now - sLastWait < minMs);
    sLastWait = now;
}

// Top of the main loop: an iteration that presented nothing still has to give the browser a turn.
void Web_LoopTick(void)
{
    static int sSkips;
    if (emscripten_get_now() - sLastWait > 20.0)
    {
        if (sSkips++ % 600 == 0)
            emscripten_log(EM_LOG_CONSOLE | EM_LOG_WARN | EM_LOG_C_STACK, "[web] main loop iteration without a presented frame (%d)", sSkips);
        web_raf();
        sLastWait = emscripten_get_now();
    }
}

// Logs game steps that take far longer than a frame (a busy loop inside the game logic).
int WebGame_StepTimed(void)
{
    const double t = emscripten_get_now();
    WebGame_Step();
    const double ms = emscripten_get_now() - t;
    if (ms > 500.0)
        emscripten_log(EM_LOG_CONSOLE | EM_LOG_WARN, "[web] one game step took %.0f ms", ms);
    return 0;
}

EM_JS(void, Web_Reload, (void), { Module.syncNow && Module.syncNow(); setTimeout(() => location.reload(), 300); });

// SDL_image (and its libpng) is not linked on the web: its only use is the DECK_SHOT debug screenshots.
int IMG_SavePNG(SDL_Surface *surface, const char *file)
{
    (void)surface;
    (void)file;
    return -1;
}

void initialize_gl4es(void);
void set_getprocaddress(void *(*fn)(const char *));
void *emscripten_GetProcAddress(const char *name);
void Web_GlInit(void)
{
    // With a loader set, gl4es probes the WebGL context (derivatives, NPOT, FBO formats) instead of
    // assuming a minimal GLES2 device.
    set_getprocaddress(emscripten_GetProcAddress);
    initialize_gl4es();
}

// The first run gets the Deck's default settings (pre.js mounts userdata/ before this runs).
__attribute__((constructor)) static void SeedSettings(void)
{
    struct stat st;
    mkdir("userdata", 0777);
    mkdir("userdata/saves", 0777);
    // logs that older web builds kept in userdata/ (perf_frames.csv grew by megabytes and slowed every save copy)
    remove("userdata/perf_frames.csv");
    remove("userdata/perf_summary.txt");
    remove("userdata/gl_errors.log");   // a diagnostic that otherwise grows by every launch
    if (stat("userdata/settings.txt", &st) != 0)
    {
        FILE *in = fopen("/seed/settings.txt", "rb"), *out;
        if (in != NULL && (out = fopen("userdata/settings.txt", "wb")) != NULL)
        {
            char buf[4096];
            size_t n;
            while ((n = fread(buf, 1, sizeof(buf), in)) > 0)
                fwrite(buf, 1, n, out);
            fclose(out);
        }
        if (in != NULL)
            fclose(in);
    }
}
