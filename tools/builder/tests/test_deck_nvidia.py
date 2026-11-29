"""tools/deck/run.sh: on a PC with NVIDIA's driver, the 32-bit game must be given the host's 32-bit libraries."""
import os
import shutil
import subprocess
import tempfile
import unittest

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
RUN_SH = os.path.join(REPO, "tools", "deck", "run.sh")
ELF32 = b"\x7fELF\x01\x01\x01" + b"\0" * 9
ELF64 = b"\x7fELF\x02\x01\x01" + b"\0" * 9


@unittest.skipUnless(os.name == "posix", "run.sh needs a Linux shell and symlinks")
class RunShNvidiaTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.dist = os.path.join(self.tmp, "dist")
        self.host = os.path.join(self.tmp, "host")
        os.makedirs(self.dist)
        shutil.copy(RUN_SH, os.path.join(self.dist, "run.sh"))
        game = os.path.join(self.dist, "pokeemerald")
        with open(game, "w") as f:
            f.write('#!/bin/sh\necho "LDPATH=${LD_LIBRARY_PATH:-}"\necho "ARGS=$*"\n')
        os.chmod(game, 0o755)
        self.proc = os.path.join(self.tmp, "nvidia-version")
        with open(self.proc, "w") as f:
            f.write("NVRM version: test\n")

    def lib(self, path, data):
        full = os.path.join(self.host, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "wb") as f:
            f.write(data)
        return full

    def link(self, path, target):
        full = os.path.join(self.host, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        os.symlink(target, full)

    def run_game(self, nvidia=True, ld_path=None):
        env = {"PATH": os.environ["PATH"], "DECK_HOST_ROOT": self.host,
               "DECK_NVIDIA_PROC": self.proc if nvidia else self.proc + ".absent"}
        if ld_path:
            env["LD_LIBRARY_PATH"] = ld_path
        r = subprocess.run(["sh", os.path.join(self.dist, "run.sh"), "A=1"], env=env, capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("ARGS=A=1", r.stdout)
        ldpath = r.stdout.split("LDPATH=")[1].splitlines()[0]
        return ldpath, r.stderr

    def linked(self, name):
        return os.path.realpath(os.path.join(self.dist, "nvidia32", name))

    def test_without_nvidia_nothing_changes(self):
        self.lib("usr/lib32/libGLX_nvidia.so.0", ELF32)
        ldpath, err = self.run_game(nvidia=False)
        self.assertEqual(ldpath, "")
        self.assertEqual(err, "")
        self.assertFalse(os.path.exists(os.path.join(self.dist, "nvidia32")))

    def test_arch_layout_takes_lib32_and_skips_64_bit_files(self):
        self.lib("usr/lib/libGLX_nvidia.so.0", ELF64)
        want = self.lib("usr/lib32/libGLX_nvidia.so.0", ELF32)
        self.lib("usr/lib32/libnvidia-glcore.so.570.1", ELF32)
        ldpath, err = self.run_game()
        self.assertEqual(ldpath, os.path.join(self.dist, "nvidia32"))
        self.assertEqual(self.linked("libGLX_nvidia.so.0"), os.path.realpath(want))
        self.assertTrue(os.path.exists(os.path.join(self.dist, "nvidia32", "libnvidia-glcore.so.570.1")))
        self.assertEqual(err, "")

    def test_debian_layout_follows_absolute_links_inside_the_host(self):
        want = self.lib("usr/lib/i386-linux-gnu/nvidia/current/libGLX_nvidia.so.570.1", ELF32)
        self.link("etc/alternatives/glx-i386", "/usr/lib/i386-linux-gnu/nvidia/current/libGLX_nvidia.so.570.1")
        self.link("usr/lib/i386-linux-gnu/libGLX_nvidia.so.0", "/etc/alternatives/glx-i386")
        ldpath, _ = self.run_game()
        self.assertEqual(ldpath, os.path.join(self.dist, "nvidia32"))
        self.assertEqual(self.linked("libGLX_nvidia.so.0"), os.path.realpath(want))

    def test_fedora_layout_uses_usr_lib_and_keeps_an_existing_search_path(self):
        self.lib("usr/lib64/libGLX_nvidia.so.0", ELF64)
        self.lib("usr/lib/libGLX_nvidia.so.570.1", ELF32)
        self.link("usr/lib/libGLX_nvidia.so.0", "libGLX_nvidia.so.570.1")
        ldpath, _ = self.run_game(ld_path="/mine")
        self.assertEqual(ldpath, os.path.join(self.dist, "nvidia32") + ":/mine")

    def test_stale_links_are_dropped_after_a_driver_update(self):
        os.makedirs(os.path.join(self.dist, "nvidia32"))
        os.symlink("/gone", os.path.join(self.dist, "nvidia32", "libnvidia-glcore.so.1.0"))
        self.lib("usr/lib32/libGLX_nvidia.so.0", ELF32)
        self.run_game()
        self.assertFalse(os.path.islink(os.path.join(self.dist, "nvidia32", "libnvidia-glcore.so.1.0")))

    def test_missing_32_bit_driver_warns_and_still_starts_the_game(self):
        self.lib("usr/lib/libGLX_nvidia.so.0", ELF64)
        ldpath, err = self.run_game()
        self.assertEqual(ldpath, "")
        self.assertIn("32-bit NVIDIA", err)


if __name__ == "__main__":
    unittest.main()
