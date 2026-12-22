#!/bin/sh
cd -- "$(dirname -- "$0")" || exit 1
exec python3 opportunity_desk.py
