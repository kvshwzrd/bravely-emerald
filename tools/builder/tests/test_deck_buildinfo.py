"""src/platform/deck/deck_buildinfo.c: what the logs say about the build and the graphics driver."""
import os
import re
import shutil
import subprocess
import tempfile
import unittest

from tools.builder.core.constants import APP_VERSION

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
DECK = os.path.join(REPO, "src", "platform", "deck")

HARNESS = r"""
#include <stdio.h>
#include "deck_buildinfo.h"
int main(int argc, char **argv)
{
    DeckBuild_WriteSummaryHeader(stdout, 32);
    DeckBuild_WriteGpu(stdout, "vendor-x", argc > 1 ? argv[1] : NULL, "4.5 test");
    return 0;
}
"""


class VersionFileTests(unittest.TestCase):
    def test_version_file_matches_the_builder_version(self):
        with open(os.path.join(REPO, "VERSION"), encoding="ascii") as f:
            self.assertEqual(f.read().strip(), APP_VERSION)


@unittest.skipUnless(shutil.which("gcc"), "needs gcc")
class BuildInfoTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.mkdtemp()
        with open(os.path.join(cls.tmp, "deck_version.h"), "w") as f:
            f.write('#define DECK_GAME_VERSION "9.8.7"\n#define DECK_GAME_COMMIT "abc1234"\n')
        main = os.path.join(cls.tmp, "main.c")
        with open(main, "w") as f:
            f.write(HARNESS)
        cls.exe = os.path.join(cls.tmp, "harness.exe")
        subprocess.run(["gcc", "-Wall", "-Werror", "-std=gnu99", "-I", cls.tmp, "-I", DECK, main,
                        os.path.join(DECK, "deck_buildinfo.c"), "-o", cls.exe], check=True)

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def run_harness(self, *args):
        return subprocess.run([self.exe, *args], check=True, capture_output=True, text=True).stdout

    def test_header_names_the_game_version_commit_platform_and_threads(self):
        out = self.run_harness("x")
        self.assertIn("BRAVELY EMERALD", out)
        self.assertIn("Game version: 9.8.7 (commit abc1234)", out)
        self.assertRegex(out, r"Platform: (Windows|Linux) \| CPU threads: 32")

    def test_header_has_no_vita_text(self):
        self.assertIsNone(re.search(r"vita|cortex|3ds|mhz", self.run_harness("x"), re.I))

    def test_gpu_line_names_the_driver(self):
        out = self.run_harness("NVIDIA GeForce RTX 3080/PCIe/SSE2")
        self.assertIn("[GPU] vendor=vendor-x | renderer=NVIDIA GeForce RTX 3080/PCIe/SSE2 | OpenGL 4.5 test", out)
        self.assertNotIn("SOFTWARE", out)

    def test_software_renderers_are_flagged(self):
        for name in ("llvmpipe (LLVM 19.1.0, 256 bits)", "softpipe", "Software Rasterizer", "GDI Generic",
                     "D3D12 (Microsoft Basic Render Driver)", "SWR (LLVM 12.0, 256 bits)"):
            with self.subTest(name=name):
                self.assertIn("WARNING: SOFTWARE RENDERER", self.run_harness(name))

    def test_hardware_renderers_are_not_flagged(self):
        for name in ("AMD Radeon Graphics (radeonsi, vangogh)", "Mesa Intel(R) UHD Graphics 770 (ADL-S GT1)",
                     "D3D12 (NVIDIA GeForce RTX 3080)", "zink Vulkan 1.3 (NVIDIA GeForce RTX 4070)"):
            with self.subTest(name=name):
                self.assertNotIn("SOFTWARE", self.run_harness(name))

    def test_missing_renderer_does_not_crash(self):
        self.assertIn("renderer=unknown", self.run_harness())


if __name__ == "__main__":
    unittest.main()
