"""
memguard.py — keeps a training run inside a memory budget, and keeps it going.

r11's first night (2026-11-19) took 35 GB of a 32 GB Mac and crawled to a
stop in swap. Nothing leaked: PyTorch's GPU allocator keeps every buffer it
has used for the next batch of the same size, strips come in many widths,
and by default it frees nothing until about 1.4× the GPU's recommended
working set — more than the machine's RAM. Live tensors were 0.2 GB.

So, on the Mac's GPU:

- A hard cap (default 45% of RAM: 14 GB on 32 GB, where the widest batch,
  48 × 2432, still trains whole). At the cap the allocator frees its own
  cache before asking for more (measured), so the cap is a ceiling, not a
  wall.
- A batch that does not fit under the cap is not dropped and the run does
  not stop: train.py splits it into parts and sums their gradients — the
  same step over the same strips. The size that failed is remembered, so a
  batch as wide is split up front next time — but only for a while: when
  the cap goes back up, or after a few hundred steps without a failure,
  whole batches are tried again (a failed try costs about a second).
  r11's second night (2026-11-20) kept one failure from a moment of low
  memory, learned with a wide margin, and split 70% of all its steps after
  the cap had long been back up.
- When the rest of the Mac runs short (simulators, builds), the cap comes
  down and batches split more; when memory is back, it goes up again. Only
  when the Mac is nearly out even at the lowest cap does the run save, let
  go of its cache and wait — then carry on from the same step.
- train.py saves a resumable point every few hundred steps, so a run that
  is killed anyway restarts where it was (night scripts loop on --resume).

On a CPU-only machine everything here is a no-op.
"""

import ctypes
import ctypes.util
import gc
import math
import os
import time

import torch

G = 2 ** 30


def mac_free_percent():
    """The share of memory macOS counts as free (what Activity Monitor's
    pressure is read from); 100 when it cannot be read."""
    try:
        libc = ctypes.CDLL(ctypes.util.find_library("c"))
        v, n = ctypes.c_int(0), ctypes.c_size_t(4)
        if libc.sysctlbyname(b"kern.memorystatus_level", ctypes.byref(v), ctypes.byref(n), None, 0) == 0:
            return int(v.value)
    except OSError:
        pass
    return 100


def ram_gb():
    return os.sysconf("SC_PAGE_SIZE") * os.sysconf("SC_PHYS_PAGES") / G


def is_oom(e):
    return isinstance(e, RuntimeError) and "out of memory" in str(e)


class MemoryGuard:
    LOW, OK, SHORT = 12, 35, 6          # % free on the Mac: lower the cap / raise it / pause
    MARGIN = 0.85                       # a learned limit sits this far under the size that failed
    FORGET = 10                         # checks (20 steps each) without a failure before trying whole again

    def __init__(self, device, budget_gb=None, log=print):
        self.on = device.type == "mps"
        self.log = log
        self.budget = budget_gb or round(0.45 * ram_gb(), 1)
        self.floor = min(self.budget, 6.0)
        self.cap = self.budget
        self.cells_per_gb = None         # strips × width that fit in a GB, learned from a batch that did not
        self.quiet = 0                   # checks since the last failure
        self.splits = 0                  # batches trained in parts since the last report
        self.paused = 0.0
        if self.on:
            self._set(self.cap)
            self.log("memory: GPU cap %.1f GB of %.0f GB RAM (Mac free %d%%)" % (self.cap, ram_gb(), mac_free_percent()))

    def _set(self, gb):
        self.cap = gb
        torch.mps.set_per_process_memory_fraction(min(1.9, gb * G / torch.mps.recommended_max_memory()))

    def release(self):
        gc.collect()
        if self.on:
            torch.mps.empty_cache()

    def parts(self, batch, width):
        """How many parts to train this batch in, from what has failed before."""
        if not self.on or self.cells_per_gb is None:
            return 1
        return max(1, min(batch, math.ceil(batch * width / (self.cells_per_gb * self.cap))))

    def failed(self, batch, width, parts):
        """A batch in `parts` parts did not fit: remember the size, give the next try."""
        self.release()
        fit = self.MARGIN * batch * width / parts / self.cap
        self.cells_per_gb = fit if self.cells_per_gb is None else min(self.cells_per_gb, fit)
        self.quiet = 0
        nxt = max(parts + 1, self.parts(batch, width))
        if nxt > batch:
            raise RuntimeError("memory: one strip %d wide does not fit in %.1f GB" % (width, self.cap))
        self.log("memory: batch %d × %d did not fit in %.1f GB as %d part(s) — now %d" %
                 (batch, width, self.cap, parts, nxt))
        return nxt

    def check(self):
        """Every few steps: follow the Mac's free memory. Returns True when
        the run should save and wait (call wait())."""
        if not self.on:
            return False
        free = mac_free_percent()
        if free < self.LOW and self.cap > self.floor:
            self.release()
            self._set(max(self.floor, round(self.cap * 0.75, 1)))
            self.log("memory: Mac at %d%% free — GPU cap down to %.1f GB" % (free, self.cap))
        elif free >= self.OK and self.cap < self.budget:
            self._set(min(self.budget, round(self.cap / 0.75, 1)))
            self.log("memory: Mac at %d%% free — GPU cap back up to %.1f GB" % (free, self.cap))
            self.cells_per_gb = None     # what failed under the lower cap may fit now: try whole
        if self.cells_per_gb is not None:
            self.quiet += 1
            if self.quiet >= self.FORGET:
                self.cells_per_gb = None
        return free < self.SHORT and self.cap <= self.floor

    def wait(self, until=20, longest=3 * 3600):
        """Hold (cache let go) until the Mac has `until`% free again, or a few
        hours have passed — then the run goes on."""
        self.release()
        t0, free = time.time(), mac_free_percent()
        self.log("memory: Mac at %d%% free even at %.1f GB — saved, waiting for %d%%" % (free, self.cap, until))
        while free < until and time.time() - t0 < longest:
            time.sleep(30)
            free = mac_free_percent()
        self.paused += time.time() - t0
        self.log("memory: going on after %.0f min (Mac %d%% free)" % ((time.time() - t0) / 60, free))

    def status(self):
        """For the 100-step line: what the GPU holds, the Mac's free share, batches split."""
        if not self.on:
            return ""
        s = "  gpu %.1f/%.1f GB  mac free %d%%" % (torch.mps.driver_allocated_memory() / G, self.cap, mac_free_percent())
        if self.splits:
            s += "  split %d" % self.splits
            self.splits = 0
        return s

    def state(self):
        return {"cells_per_gb": self.cells_per_gb, "cap": self.cap}

    def load(self, st):
        if st and self.on:
            self.cells_per_gb = st.get("cells_per_gb")
