"""Write the agent's icon (the same drawing as the tray icon) as a multi-size .ico.

python scripts/make_icon.py [out.ico]      default: build/pcpulse.ico
"""

from __future__ import annotations

import sys
from pathlib import Path

AGENT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(AGENT))

from pcpulse_agent.tray import make_icon_image  # noqa: E402

SIZES = [16, 24, 32, 48, 64, 128, 256]


def main(argv: list[str]) -> int:
    out = Path(argv[0]) if argv else AGENT / "build" / "pcpulse.ico"
    out.parent.mkdir(parents=True, exist_ok=True)
    make_icon_image(256).save(out, format="ICO", sizes=[(s, s) for s in SIZES])
    print(out)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
