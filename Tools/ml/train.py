"""
train.py — trains the chord reader on chordgen.py's strips; exports Core ML.

The model reads a whole strip above a staff — HEIGHT pixels high, any
width — and gives, for every two pixels across, how likely each character
is there (CTC). That is both what the chords say and where they are: a
chord's characters come out at the columns they were printed in, which is
where the app draws the transposed chord. Reading a strip whole, not chord
by chord, is the point: cutting a row into chords was itself where the old
reader went wrong (「FsusF」 touching, 「B♭/F F」 read as one chord).

Run (in an env with torch 2.7 and coremltools 9 — see SolaPraise-testdata/ml):
    python train.py <fonts> <outdir> [--steps N] [--resume ckpt.pt] [--mem-gb G]
    python train.py <fonts> <outdir> --export ckpt.pt        # → ChordReader.mlpackage

Memory (memguard.py): the GPU is held to --mem-gb (default 45% of RAM);
a batch that does not fit is trained in parts, the cap follows the rest of
the Mac, and <outdir>/resume.pt is saved every --save-every steps — a run
killed anyway goes on from there with --resume <outdir>/resume.pt.
"""

import argparse
import os
import random
import sys
import time

import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F
from torch.utils.data import DataLoader, IterableDataset

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import chordgen  # noqa: E402
import memguard  # noqa: E402

# Index 0 is CTC's blank. Changing this changes the model's outputs:
# ChordReader.swift has the same string.
ALPHABET = " #()+/0123456789ABCDEFGMabdgijmnsuø°"
HEIGHT = chordgen.HEIGHT
MAX_WIDTH = 2400


def sample(fonts):
    """One strip, as the model sees it. A face FreeType chokes on now and
    then (「stack overflow」 in a hinting program) costs a retry, not the run."""
    while True:
        try:
            img, label = chordgen.strip(fonts)
        except OSError as e:
            if "cannot open resource" in str(e):   # a face that is not there: never retried
                raise
            continue
        a = np.asarray(img, dtype=np.float32)
        if a.shape[1] <= MAX_WIDTH:
            return torch.from_numpy((255.0 - a) / 255.0)[None], label


def encode(label):
    return [ALPHABET.index(c) + 1 for c in label if c in ALPHABET]


def decode_greedy(logits):
    """Best path: the likeliest character per column, repeats and blanks dropped."""
    best = logits.argmax(-1).tolist()
    out, prev = [], 0
    for k in best:
        if k != prev and k != 0:
            out.append(ALPHABET[k - 1])
        prev = k
    return "".join(out)


class Strips(IterableDataset):
    def __init__(self, fonts_dir, seed):
        self.fonts_dir, self.seed = fonts_dir, seed

    def __iter__(self):
        info = torch.utils.data.get_worker_info()
        wid = info.id if info else 0
        random.seed(self.seed * 1000 + wid + int(time.time() * 1000) % 100000)
        fonts = chordgen.Fonts(self.fonts_dir, os.path.join(self.fonts_dir, "inventory.json"))
        while True:
            yield sample(fonts)


def collate(batch):
    # Padded to a multiple of 128: every new shape costs the GPU a compile.
    width = max(x.shape[-1] for x, _ in batch)
    width += (-width) % 128
    xs = torch.zeros(len(batch), 1, HEIGHT, width)
    for i, (x, _) in enumerate(batch):
        xs[i, :, :, :x.shape[-1]] = x
    labels = [l for _, l in batch]
    targets = [encode(l) for l in labels]
    return xs, torch.tensor([x.shape[-1] // 2 for x, _ in batch]), targets, labels


def block(cin, cout):
    return [nn.Conv2d(cin, cout, 3, padding=1, bias=False), nn.BatchNorm2d(cout), nn.ReLU(inplace=True)]


class BlurMaxPool(nn.Module):
    """A max pool that does not alias (r10a): the max over the window at
    every pixel, then a [1 2 1] blur before keeping every other one. A
    plain strided max pool reads a strip moved one pixel differently —
    r9b's greedy reading changed on 4–5% of chords for a 1 px move of its
    own training strips (2026-11-17). Same output size and centres as
    MaxPool2d(k), no weights: a checkpoint of the old model loads as is."""

    def __init__(self, k):
        super().__init__()
        self.k = k
        fh = torch.tensor([1.0, 2.0, 1.0]) if k[0] > 1 else torch.tensor([1.0])
        fw = torch.tensor([1.0, 2.0, 1.0]) if k[1] > 1 else torch.tensor([1.0])
        f = fh[:, None] * fw[None, :]
        self.register_buffer("f", (f / f.sum())[None, None], persistent=False)

    def forward(self, x):
        kh, kw = self.k
        x = F.max_pool2d(F.pad(x, (0, kw - 1, 0, kh - 1), mode="replicate"), self.k, stride=1)
        ph, pw = (1 if kh > 1 else 0), (1 if kw > 1 else 0)
        x = F.pad(x, (pw, 0, ph, 0), mode="replicate")
        return F.conv2d(x, self.f.expand(x.shape[1], 1, -1, -1), stride=self.k, groups=x.shape[1])


class ChordReader(nn.Module):
    """Convolutions down the strip to one column of features every two
    pixels across, then dilated convolutions along the row for context — a
    ♭ is told from a 「b」 partly by what stands before it. No recurrence:
    it trains several times faster on the Mac's GPU and runs on the Neural
    Engine."""

    def __init__(self, classes=len(ALPHABET) + 1):
        super().__init__()
        self.cnn = nn.Sequential(
            *block(1, 32), BlurMaxPool((2, 2)),                                # 32 × W/2
            *block(32, 64), BlurMaxPool((2, 1)),                               # 16
            *block(64, 96), BlurMaxPool((2, 1)),                               # 8
            *block(96, 128), *block(128, 128), BlurMaxPool((2, 1)),            # 4
            nn.Conv2d(128, 256, (4, 1), bias=False), nn.BatchNorm2d(256), nn.ReLU(inplace=True),   # 1
        )
        context = []
        for d in [1, 2, 4, 8, 16, 1]:
            context += [nn.Conv1d(256, 256, 5, padding=2 * d, dilation=d, bias=False), nn.BatchNorm1d(256),
                        nn.ReLU(inplace=True)]
        self.context = nn.Sequential(*context)
        self.out = nn.Conv1d(256, classes, 1)

    def forward(self, x):                      # x: B × 1 × HEIGHT × W, ink = 1
        f = self.cnn(x).squeeze(2)             # B × 256 × W/2
        f = f + self.context(f)
        return self.out(f).transpose(1, 2)     # B × W/2 × classes (logits)


def infer(model, device, xs, guard=None):
    """The model's logits for a batch, in halves (and halves of those) if
    it does not fit under the memory cap (memguard.py)."""
    parts = 1
    while True:
        try:
            return torch.cat([model(p.to(device)).float().cpu() for p in xs.chunk(parts)])
        except RuntimeError as e:
            if not memguard.is_oom(e) or parts >= xs.shape[0]:
                raise
        if guard:
            guard.release()
        parts *= 2


def step_loss(model, device, xs, lengths, targets, parts):
    """One step's gradients over the batch, in `parts` parts when it does not
    fit whole (memguard.py): each part's loss weighed by its share of the
    batch, so the summed gradients are the whole batch's."""
    n, total = xs.shape[0], 0.0
    for idx in torch.arange(n).chunk(parts):
        with torch.autocast(device.type, dtype=torch.float16, enabled=device.type == "mps"):
            logits = model(xs[idx].to(device))
        log_probs = F.log_softmax(logits.float(), -1).transpose(0, 1).cpu()   # T × B × C
        tt = [targets[i] for i in idx.tolist()]
        flat = torch.tensor([t for t_ in tt for t in t_], dtype=torch.long)
        target_lengths = torch.tensor([len(t_) for t_ in tt], dtype=torch.long)
        loss = F.ctc_loss(log_probs, flat, lengths[idx], target_lengths, blank=0, zero_infinity=True)
        loss = loss * (len(idx) / n)
        loss.backward()
        total += loss.item()
    return total


def evaluate(model, device, batches, guard=None):
    model.eval()
    right = total = chars = errors = 0
    with torch.no_grad():
        for xs, _, _, labels in batches:
            logits = infer(model, device, xs, guard)
            for i, label in enumerate(labels):
                got = decode_greedy(logits[i])
                right += got == label
                total += 1
                chars += max(1, len(label))
                errors += levenshtein(got, label)
    model.train()
    return right / total, errors / chars


def levenshtein(a, b):
    prev = list(range(len(b) + 1))
    for i, ca in enumerate(a, 1):
        cur = [i]
        for j, cb in enumerate(b, 1):
            cur.append(min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (ca != cb)))
        prev = cur
    return prev[-1]


def train(args):
    device = torch.device("mps" if torch.backends.mps.is_available() else "cpu")
    model = ChordReader().to(device)
    opt = torch.optim.AdamW(model.parameters(), lr=args.lr, weight_decay=1e-4)
    sched = torch.optim.lr_scheduler.OneCycleLR(opt, max_lr=args.lr, total_steps=args.steps, pct_start=0.05)
    guard = memguard.MemoryGuard(device, args.mem_gb, log=lambda s: print(s, flush=True))
    start, running = 0, 0.0
    if args.init:
        # Weights only, a fresh schedule: a fine-tune on a changed generator.
        model.load_state_dict(torch.load(args.init, map_location="cpu")["model"])
    if args.resume:
        # Overrides --init: a run carrying on (night scripts restart a killed run from resume.pt).
        ck = torch.load(args.resume, map_location="cpu")
        model.load_state_dict(ck["model"])
        opt.load_state_dict(ck["opt"])
        sched.load_state_dict(ck["sched"])
        start, running = ck["step"], ck.get("running", 0.0)
        guard.load(ck.get("guard"))
        print("resumed at step %d" % start, flush=True)
    print("params %.2fM" % (sum(p.numel() for p in model.parameters()) / 1e6), flush=True)

    loader = DataLoader(Strips(args.fonts, 1), batch_size=args.batch, num_workers=args.workers,
                        collate_fn=collate, prefetch_factor=4, persistent_workers=True)
    # A fixed set to watch: same strips every time.
    random.seed(12345)
    fonts = chordgen.Fonts(args.fonts, os.path.join(args.fonts, "inventory.json"))
    val = []
    for _ in range(16):
        val.append(collate([sample(fonts) for _ in range(32)]))

    def save_resume():
        # Written aside and moved into place: a run killed mid-save keeps the last good one.
        tmp = os.path.join(args.out, "resume.pt.tmp")
        torch.save({"model": model.state_dict(), "opt": opt.state_dict(), "sched": sched.state_dict(),
                    "step": step, "running": running, "guard": guard.state()}, tmp)
        os.replace(tmp, os.path.join(args.out, "resume.pt"))

    step, t0, t0_step = start, time.time(), start
    model.train()
    for xs, lengths, targets, _ in loader:
        if step >= args.steps:
            break
        parts = guard.parts(xs.shape[0], xs.shape[-1])
        while True:
            try:
                opt.zero_grad(set_to_none=True)
                loss = step_loss(model, device, xs, lengths, targets, parts)
                break
            except RuntimeError as e:
                if not memguard.is_oom(e):
                    raise
            # Out of the except block first, so the failed try's tensors are gone.
            opt.zero_grad(set_to_none=True)
            parts = guard.failed(xs.shape[0], xs.shape[-1], parts)
        guard.splits += parts > 1
        torch.nn.utils.clip_grad_norm_(model.parameters(), 5.0)
        opt.step()
        sched.step()
        step += 1
        running = 0.98 * running + 0.02 * loss if step > start + 1 else loss
        if step % 100 == 0:
            print("step %d  loss %.3f  lr %.2e  %.1f steps/s%s" % (step, running, sched.get_last_lr()[0],
                                                                   (step - t0_step) / (time.time() - t0),
                                                                   guard.status()), flush=True)
            t0, t0_step = time.time(), step
        if step % 20 == 0 and guard.check():
            save_resume()
            guard.wait()
            t0, t0_step = time.time(), step
        if step % args.save_every == 0 and step < args.steps:
            save_resume()
        if step % args.every == 0 or step == args.steps:
            acc, cer = evaluate(model, device, val, guard)
            print("step %d  synthetic: rows exact %.3f  char error %.4f" % (step, acc, cer), flush=True)
            path = os.path.join(args.out, "ckpt-%06d.pt" % step)
            torch.save({"model": model.state_dict(), "opt": opt.state_dict(), "sched": sched.state_dict(),
                        "step": step}, path)
            torch.save({"model": model.state_dict(), "step": step}, os.path.join(args.out, "latest.pt"))


def export(args):
    import coremltools as ct
    model = ChordReader()
    model.load_state_dict(torch.load(args.export, map_location="cpu")["model"])
    model.eval()
    example = torch.zeros(1, 1, HEIGHT, 1000)
    traced = torch.jit.trace(model, example)
    mlmodel = ct.convert(
        traced,
        inputs=[ct.TensorType(name="strip", shape=(1, 1, HEIGHT, ct.RangeDim(lower_bound=32, upper_bound=4096,
                                                                              default=1000)))],
        outputs=[ct.TensorType(name="logits")],
        minimum_deployment_target=ct.target.iOS17,
        compute_precision=ct.precision.FLOAT16,
    )
    mlmodel.short_description = ("Chord symbols in the strip above a staff: per two pixels across, "
                                 "logits over CTC blank + " + ALPHABET)
    mlmodel.user_defined_metadata["alphabet"] = ALPHABET
    mlmodel.user_defined_metadata["height"] = str(HEIGHT)
    path = os.path.join(args.out, "ChordReader.mlpackage")
    mlmodel.save(path)
    print("saved", path)


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("fonts")
    p.add_argument("out")
    p.add_argument("--steps", type=int, default=14000)
    p.add_argument("--batch", type=int, default=48)
    p.add_argument("--lr", type=float, default=1e-3)
    p.add_argument("--workers", type=int, default=8)
    p.add_argument("--every", type=int, default=2000)
    p.add_argument("--resume")
    p.add_argument("--init")
    p.add_argument("--export")
    p.add_argument("--mem-gb", type=float, help="GPU memory cap (memguard.py); default 45%% of RAM")
    p.add_argument("--save-every", type=int, default=250, help="steps between resume.pt saves")
    a = p.parse_args()
    os.makedirs(a.out, exist_ok=True)
    export(a) if a.export else train(a)
    # The data workers never finish on their own (they draw forever), and
    # Python waits for them at exit.
    sys.stdout.flush()
    os._exit(0)
