/* Forced include for the web build: GL entry points come from gl4es, not straight from WebGL. */
#ifdef __EMSCRIPTEN__
#define SDL_GL_GetProcAddress gl4es_GetProcAddress
#endif
