"""Record the local Studio regression and assemble a README GIF with Pillow."""

import io
from pathlib import Path
import subprocess
import tempfile

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[1]
CAPTURE_ROOT = ROOT / "demo" / "out" / "playwright"
OUTPUT = ROOT / "docs" / "demo.gif"
VIEWPORT = (1280, 800)
MAX_BYTES = 500_000
STEPS = [
    ("01-raft-pass", "Raft passes the safety check", "The safe preset checks ElectionSafety across 282 distinct states."),
    ("02-raft-root", "Inject Bug reveals a double vote", "Root jumps to state 4 and highlights GrantVote(n1, n2) in the SVG."),
    ("03-deadlock-guards", "Two Locks reaches a circular wait", "The six rows show each false guard and the value observed at state 3."),
    ("04-coverage-source", "Action Coverage opens the source", "Clicking TakeSecond selects its definition in the TLA+ editor."),
    ("05-deadlock-replay", "Trace Replay validates the deadlock path", "The ITF trace reaches the lock cycle through two legal transitions."),
    ("06-simulate-root", "Seed 42 finds a 24-RM commit bug", "TMCommit fires at state 17 before all resource managers are ready."),
    ("07-simulate-replay", "Replay reproduces the consistency violation", "TCConsistent fails at ITF index 17, the final sampled state."),
]


def captioned_frames(directory):
    headline = ImageFont.load_default(size=23)
    detail = ImageFont.load_default(size=17)
    frames = []
    for i, (name, title, description) in enumerate(STEPS, 1):
        with Image.open(directory / f"{name}.png") as shot:
            if shot.size != VIEWPORT:
                raise ValueError(f"Unexpected capture size for {name}: {shot.size}")
            frame = Image.new("RGB", (shot.width, shot.height + 68), "#101d31")
            frame.paste(shot, (0, 68))
        draw = ImageDraw.Draw(frame)
        for text, xy, font, color in [
            (f"{i}/{len(STEPS)}   {title}", (22, 8), headline, "#f1f5f9"),
            (description, (22, 38), detail, "#bae6fd"),
        ]:
            if draw.textbbox(xy, text, font=font)[2] > frame.width - 22:
                raise ValueError(f"Caption does not fit: {text}")
            draw.text(xy, text, font=font, fill=color)
        frames.append(frame)
    return frames


def encode(frames):
    # Use a common palette to limit changes between frames. Keep the
    # screenshots at their original resolution and avoid dithering text.
    width, height = frames[0].size
    samples = Image.new("RGB", (width // 2, (height // 2) * len(frames)))
    for i, frame in enumerate(frames):
        samples.paste(frame.resize((width // 2, height // 2)), (0, i * (height // 2)))
    for colors in (256, 128, 96, 64, 48, 32, 24, 16):
        palette = samples.quantize(colors=colors)
        indexed = [frame.quantize(palette=palette, dither=Image.Dither.NONE) for frame in frames]
        output = io.BytesIO()
        indexed[0].save(
            output, format="GIF", save_all=True, append_images=indexed[1:],
            duration=2200, loop=0, optimize=True, disposal=1,
        )
        if output.tell() <= MAX_BYTES:
            return output.getvalue()
    raise ValueError(f"GIF exceeds {MAX_BYTES:,} bytes after palette reduction")


def main():
    CAPTURE_ROOT.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="demo-frames-", dir=CAPTURE_ROOT) as temp:
        subprocess.run(
            ["node", "demo/studio_browser.js", "--capture-dir", temp],
            cwd=ROOT, check=True,
        )
        contents = encode(captioned_frames(Path(temp)))

    with Image.open(io.BytesIO(contents)) as gif:
        if gif.n_frames != len(STEPS):
            raise ValueError(f"Expected {len(STEPS)} frames, got {gif.n_frames}")
        for i in range(gif.n_frames):
            gif.seek(i)
            if gif.info.get("duration") != 2200:
                raise ValueError(f"Unexpected duration for frame {i + 1}")
    OUTPUT.write_bytes(contents)
    print(f"docs/demo.gif: {len(contents):,} bytes, {len(STEPS)} frames, 2.2 s/frame")


if __name__ == "__main__":
    main()
