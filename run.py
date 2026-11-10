#!/usr/bin/env python3
"""Compatibility entry point for existing playbook commands."""
import sys

from nrun import main


if __name__ == "__main__":
    sys.exit(main(require_playbook=True, default_verbose=True))
