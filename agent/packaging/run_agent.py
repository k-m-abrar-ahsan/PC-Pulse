"""PyInstaller entry point: the same as ``python -m pcpulse_agent``."""

import multiprocessing
import sys

from pcpulse_agent.__main__ import main

if __name__ == "__main__":
    multiprocessing.freeze_support()
    sys.exit(main())
