# Demo training run for SpectaShell's recordings: a live dashboard, redrawn a few times a second.
import math, random, re, shutil, signal, sys, time

random.seed(14)
OUT = sys.stdout
START = time.time() - 2 * 3600 - 17 * 60   # a run well under way
TOTAL = 12500          # steps in the run
STEPS_PER_SEC = 24
EPOCH_STEPS = 417

def rgb(r, g, b): return f"\x1b[38;2;{r};{g};{b}m"
def bg(r, g, b): return f"\x1b[48;2;{r};{g};{b}m"
RESET, BOLD, DIM = "\x1b[0m", "\x1b[1m", "\x1b[2m"
AMBER, CYAN, GREEN, RED = rgb(255, 184, 77), rgb(103, 232, 249), rgb(52, 211, 153), rgb(248, 113, 113)
GREY, WHITE, MUTED, LINE = rgb(138, 142, 152), rgb(233, 234, 237), rgb(168, 172, 180), rgb(52, 56, 64)

ANSI = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]")

def visible(text): return len(ANSI.sub("", text))

def fit(text, width):
    """The text cut to `width` visible characters, its colours kept."""
    out, seen = "", 0
    for part in re.split(r"(\x1b\[[0-9;?]*[A-Za-z])", text):
        if ANSI.fullmatch(part or "x"):
            out += part
        else:
            out += part[:max(0, width - seen)]
            seen += len(part)
    return out + RESET

def blend(a, b, t):
    return tuple(round(x + (y - x) * t) for x, y in zip(a, b))

def loss_at(step):
    return 0.42 + 2.1 * math.exp(-step / 2600) + 0.05 * math.sin(step / 140) + random.uniform(-0.025, 0.025)

def val_at(step):
    return 0.55 + 1.9 * math.exp(-step / 3000) + random.uniform(-0.015, 0.015)

def duration(seconds):
    seconds = int(seconds)
    h, m = divmod(seconds // 60, 60)
    return f"{h}h {m:02d}m" if h else f"{m}m {seconds % 60:02d}s"

def box(title, lines, width, colour=LINE):
    """A panel: a rounded frame with its title, the lines inside padded to the width."""
    inner = width - 2
    head = f"{colour}╭─ {RESET}{BOLD}{WHITE}{title}{RESET}{colour} " + "─" * max(0, inner - len(title) - 3) + f"╮{RESET}"
    out = [head]
    for text, visible in lines:
        out.append(f"{colour}│{RESET}{text}{' ' * max(0, inner - visible)}{colour}│{RESET}")
    out.append(f"{colour}╰" + "─" * inner + f"╯{RESET}")
    return out

def bar(fraction, width, start=(255, 184, 77), end=(240, 138, 28)):
    """A smooth gradient bar of eighths."""
    cells = fraction * width
    full = int(cells)
    out = ""
    for i in range(full):
        out += rgb(*blend(start, end, i / max(1, width - 1))) + "█"
    if full < width:
        part = " ▏▎▍▌▋▊▉"[int((cells - full) * 8)]
        out += rgb(*blend(start, end, full / max(1, width - 1))) + part
        out += LINE + "░" * (width - full - 1)
    return out + RESET

def chart(series, width, height):
    """Braille lines: each cell 2×4 dots; series drawn in their colours, the later over the earlier."""
    dots_w, dots_h = width * 2, height * 4
    cells = [[0] * width for _ in range(height)]
    colour = [[None] * width for _ in range(height)]
    values = [v for s, _ in series for v in s]
    lo, hi = min(values), max(values)
    span = (hi - lo) or 1
    bit = {(0, 0): 0x01, (0, 1): 0x02, (0, 2): 0x04, (1, 0): 0x08, (1, 1): 0x10, (1, 2): 0x20, (0, 3): 0x40, (1, 3): 0x80}
    def dot(x, y, c):
        cx, cy = x // 2, y // 4
        cells[cy][cx] |= bit[(x % 2, y % 4)]
        colour[cy][cx] = c
    for points, c in series:
        n = len(points)
        prev = None
        for i, v in enumerate(points):
            x = round(i * (dots_w - 1) / max(1, n - 1))
            y = round((hi - v) / span * (dots_h - 1))
            if prev is None:
                dot(x, y, c)
            else:
                # A solid line from the previous point: every dot between, along the longer axis.
                px, py = prev
                steps = max(abs(x - px), abs(y - py), 1)
                for k in range(steps + 1):
                    dot(round(px + (x - px) * k / steps), round(py + (y - py) * k / steps), c)
            prev = (x, y)
    rows = []
    for r in range(height):
        rows.append("".join((colour[r][c] or "") + chr(0x2800 + cells[r][c]) for c in range(width)) + RESET)
    return rows, lo, hi

def meter(name, value, width):
    tint = blend((52, 211, 153), (255, 184, 77), max(0, (value - 0.6) / 0.4))
    filled = round(value * width)
    return f"{MUTED}{name}{RESET} {rgb(*tint)}{'▮' * filled}{LINE}{'▮' * (width - filled)}{RESET} {WHITE}{value * 100:3.0f}%{RESET}"

def frame(step, losses, vals, events, gpus):
    cols, rows = shutil.get_terminal_size((100, 32))
    cols = max(40, cols)
    elapsed = time.time() - START
    lines = []
    # The title bar.
    title = f" ◆ vit-train  ViT-B/16 · ImageNet-1k · run 14"
    right = f"studio · {duration(elapsed)} "
    if len(title) + len(right) > cols:
        title = " ◆ vit-train  run 14"
    pad = max(1, cols - len(title) - len(right))
    lines.append(bg(26, 20, 10) + AMBER + BOLD + title + RESET + bg(26, 20, 10) + " " * pad + MUTED + right + RESET)
    # The progress.
    epoch = step // EPOCH_STEPS + 1
    frac = step / TOTAL
    eta = (TOTAL - step) / STEPS_PER_SEC * 9
    if cols >= 84:
        label, tail = f" epoch {epoch:2d}/30  step {step:,}/{TOTAL:,} ", f" {frac * 100:4.1f}%  ETA {duration(eta)} "
    else:
        label, tail = f" epoch {epoch}/30 ", f" {frac * 100:.0f}%  ETA {duration(eta)} "
    width = max(10, cols - len(label) - len(tail))
    lines.append("")
    lines.append(WHITE + label + RESET + bar(frac, width) + WHITE + tail + RESET)
    lines.append("")
    wide = cols >= 84
    chart_w = (cols - 34 if wide else cols) - 2
    plot_h = max(4, min(max(15, rows // 2), rows - 17) if wide else min(8, rows - 26))
    plot, lo, hi = chart([(vals, CYAN), (losses, AMBER)], chart_w - 8, plot_h)
    body = []
    for i, row in enumerate(plot):
        axis = f"{hi:5.2f} " if i == 0 else f"{lo:5.2f} " if i == len(plot) - 1 else "      "
        body.append((f"{GREY}{axis}{RESET}{row}", 6 + chart_w - 8))
    legend = f"{AMBER}━ train {losses[-1]:.3f}{RESET}   {CYAN}━ val {vals[-1]:.3f}{RESET}"
    body.append((" " + legend, 1 + len(f"━ train {losses[-1]:.3f}   ━ val {vals[-1]:.3f}")))
    left = box("loss", body, chart_w + 2 if not wide else chart_w + 2)
    gpu_lines = [(" " + meter(f"gpu{i}", g, 12), 1 + 4 + 1 + 12 + 5) for i, g in enumerate(gpus)]
    throughput = 1690 + 70 * math.sin(elapsed / 3) + random.uniform(-15, 15)
    gpu_lines.append(("", 0))
    gpu_lines.append((f" {MUTED}img/s{RESET} {WHITE}{BOLD}{throughput:,.0f}{RESET}", 7 + len(f"{throughput:,.0f}")))
    gpu_lines.append((f" {MUTED}lr{RESET}    {WHITE}3.0e-4{RESET}", 13))
    right_box = box("4× GPU", gpu_lines, 32)
    if wide:
        for a, b in zip(left + [""] * (len(right_box) - len(left)), right_box + [""] * (len(left) - len(right_box))):
            lines.append(a + " " + b if a else " " * (chart_w + 3) + b)
    else:
        lines += left + right_box
    # The event log.
    lines.append("")
    room = max(2, rows - len(lines) - 1)
    for when, mark, text in events[-room:]:
        lines.append(fit(f" {GREY}{when}{RESET}  {mark} {text}", cols))
    while len(lines) < rows:
        lines.append("")
    OUT.write("\x1b[H" + "\n".join(f"{l}\x1b[K" for l in lines[:rows]) + "\x1b[J")
    OUT.flush()

def stamp():
    return time.strftime("%H:%M:%S")

def main():
    OUT.write("\x1b[?1049h\x1b[?25l")
    def leave(*_):
        OUT.write("\x1b[?25h\x1b[?1049l")
        OUT.flush()
        sys.exit(0)
    for s in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(s, leave)
    step = 3200
    losses = [loss_at(s) for s in range(step - 3000, step, 30)]
    vals = [val_at(s) for s in range(step - 3000, step, 30)]
    def ago(minutes): return time.strftime("%H:%M:%S", time.localtime(time.time() - minutes * 60))
    events = [(ago(41), f"{GREEN}✓{RESET}", f"checkpoint saved  {MUTED}ckpt/step-2000.pt{RESET}"),
              (ago(40), f"{CYAN}◆{RESET}", f"eval  top-1 {WHITE}{BOLD}66.4%{RESET}  {GREEN}↑ 3.2{RESET}"),
              (ago(23), f"{AMBER}▲{RESET}", f"lr warmup done  {MUTED}3.0e-4, cosine to 30 epochs{RESET}"),
              (ago(21), f"{GREEN}✓{RESET}", f"checkpoint saved  {MUTED}ckpt/step-2500.pt{RESET}"),
              (ago(2), f"{GREEN}✓{RESET}", f"checkpoint saved  {MUTED}ckpt/step-3000.pt{RESET}"),
              (ago(1), f"{CYAN}◆{RESET}", f"eval  top-1 {WHITE}{BOLD}71.8%{RESET}  {GREEN}↑ 2.1{RESET}")]
    gpus = [0.93, 0.95, 0.91, 0.96]
    acc = 71.8
    last = time.time()
    plotted = step  # the chart takes a point every 30 steps, as its history was drawn
    while True:
        now = time.time()
        step = min(TOTAL, step + max(1, round((now - last) * STEPS_PER_SEC)))
        last = now
        if step - plotted >= 30:
            plotted = step
            losses.append(loss_at(step)); vals.append(val_at(step))
            losses, vals = losses[-100:], vals[-100:]
        gpus = [min(0.99, max(0.78, g + random.uniform(-0.03, 0.03))) for g in gpus]
        if step // 250 != (step - STEPS_PER_SEC // 5) // 250:
            events.append((stamp(), f"{GREEN}✓{RESET}", f"checkpoint saved  {MUTED}ckpt/step-{step // 250 * 250}.pt{RESET}"))
        if random.random() < 0.02:
            acc += random.uniform(0.2, 0.9)
            events.append((stamp(), f"{CYAN}◆{RESET}", f"eval  top-1 {WHITE}{BOLD}{acc:.1f}%{RESET}  {GREEN}↑ {random.uniform(0.2, 0.9):.1f}{RESET}"))
        events = events[-12:]
        frame(step, losses, vals, events, gpus)
        time.sleep(0.2)

def log_main():
    """The run as lines, for a log or a pane beside the dashboard; on the recording's cue (a file .cue in the home)
    the loss goes to nan and the run stops, as a diverging run does."""
    import os
    cue = os.path.expanduser("~/.cue")
    # The run so far, at once, as a log one comes back to holds it.
    for earlier in range(50, 3201, 50):
        filled = max(0, min(10, round((2.6 - loss_at(earlier)) / 2.2 * 10)))
        print(f"{GREY}step {earlier:6,}{RESET}  {WHITE}loss {loss_at(earlier):.4f}{RESET}  {AMBER}{'▰' * filled}"
              f"{LINE}{'▱' * (10 - filled)}{RESET}  {CYAN}val {val_at(earlier):.3f}{RESET}", flush=True)
    step = 3200
    while True:
        step += 50
        loss = loss_at(step)
        if os.path.exists(cue):
            os.remove(cue)
            print(f"{GREY}step {step:6,}{RESET}  {RED}{BOLD}loss: nan{RESET}  {MUTED}grad norm inf at layer 11{RESET}", flush=True)
            time.sleep(0.6)
            print(f"{RED}✗ run 14 stopped at step {step:,}{RESET}", flush=True)
            return
        filled = max(0, min(10, round((2.6 - loss) / 2.2 * 10)))
        line = (f"{GREY}step {step:6,}{RESET}  {WHITE}loss {loss:.4f}{RESET}  {AMBER}{'▰' * filled}{LINE}{'▱' * (10 - filled)}{RESET}"
                f"  {CYAN}val {val_at(step):.3f}{RESET}")
        if shutil.get_terminal_size((100, 32)).columns >= 64:
            line += f"  {MUTED}{1690 + random.uniform(-40, 40):,.0f} img/s{RESET}"
        print(line, flush=True)
        time.sleep(0.7)

log_main() if "--log" in sys.argv else main()
