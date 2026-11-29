// What the logs say about the build and the graphics driver, so a player's report is enough to start from.
#ifndef GUARD_DECK_BUILDINFO_H
#define GUARD_DECK_BUILDINFO_H

#include <stdio.h>

const char *DeckBuild_Version(void);  // "<version> (commit <hash>)"
const char *DeckBuild_Platform(void); // "Windows" or "Linux"
// Non-zero when the GL_RENDERER string names a driver that draws on the CPU.
int DeckBuild_IsSoftwareRenderer(const char *renderer);
// The first lines of perf_summary.txt.
void DeckBuild_WriteSummaryHeader(FILE *f, int cpuThreads);
// The [GPU] line, followed by a warning when the renderer is a software one. NULL strings are allowed.
void DeckBuild_WriteGpu(FILE *f, const char *vendor, const char *renderer, const char *glVersion);

#endif
