# Demo training log for SpectaShell's screenshots: prints a plausible run, slowly.
import time, math, random
random.seed(7)
for step in range(1, 100000):
    loss = 2.4 * math.exp(-step / 900) + 0.31 + random.uniform(-0.02, 0.02)
    if step % 50 == 0:
        print(f"step {step:6d}  loss {loss:.4f}  lr 3.0e-4  {random.uniform(410, 440):.0f} img/s", flush=True)
    time.sleep(0.02)
