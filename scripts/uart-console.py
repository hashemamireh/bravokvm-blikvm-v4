#!/usr/bin/env python3
"""Reconnecting serial console for the BliKVM v4's on-board CH340 (UART0).

Unplugging the board removes the USB serial device. This console waits for it
to come back and reopens it, so a cold boot is captured from the first line.
Everything received is appended to a log file.

    scripts/uart-console.py [--port auto|/dev/cu.usbserial-10] [--log FILE]

Keys are sent to the board as typed (Ctrl-C included). Ctrl-] quits.
Anything written to the input FIFO (default ~/.cache/blikvm-uart/in, see
scripts/uart-send) is sent to the board too, so tools can drive the console.
Standard library only (termios/select): no pyserial needed.
"""
from __future__ import annotations  # macOS ships Python 3.9

import argparse
import datetime
import glob
import os
import select
import sys
import termios
import time
import tty

BAUD = termios.B115200
QUIT = b"\x1d"  # Ctrl-]


def default_log() -> str:
    here = os.path.dirname(os.path.abspath(__file__))
    return os.path.join(here, "..", "..", "firmware-images", "uart-logs", "console.log")


def find_port(arg: str) -> str | None:
    if arg != "auto":
        return arg if os.path.exists(arg) else None
    ports = sorted(glob.glob("/dev/cu.usbserial-*") + glob.glob("/dev/cu.wchusbserial*"))
    return ports[0] if ports else None


def open_port(path: str) -> int:
    fd = os.open(path, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
    # Exclusive use (like screen): a second console gets EBUSY instead of
    # silently splitting the incoming data with this one.
    import fcntl
    fcntl.ioctl(fd, termios.TIOCEXCL)
    attrs = termios.tcgetattr(fd)
    attrs[0] = 0                                   # iflag: raw, no flow control
    attrs[1] = 0                                   # oflag
    attrs[2] = termios.CS8 | termios.CREAD | termios.CLOCAL
    attrs[3] = 0                                   # lflag
    attrs[4] = attrs[5] = BAUD
    attrs[6][termios.VMIN] = 1
    attrs[6][termios.VTIME] = 0
    termios.tcsetattr(fd, termios.TCSANOW, attrs)
    return fd


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", default="auto")
    ap.add_argument("--log", default=default_log())
    ap.add_argument("--fifo", default=os.path.expanduser("~/.cache/blikvm-uart/in"))
    args = ap.parse_args()
    os.makedirs(os.path.dirname(args.fifo), exist_ok=True)
    if not os.path.exists(args.fifo):
        os.mkfifo(args.fifo, 0o600)
    # Keep our own writer open so the reader never sees EOF between senders.
    fifo_r = os.open(args.fifo, os.O_RDONLY | os.O_NONBLOCK)
    fifo_w = os.open(args.fifo, os.O_WRONLY)
    os.makedirs(os.path.dirname(os.path.abspath(args.log)), exist_ok=True)
    log = open(args.log, "ab", buffering=0)

    def note(msg: str) -> None:
        line = f"\r\n[uart-console {datetime.datetime.now():%Y-%m-%d %H:%M:%S}] {msg}\r\n"
        sys.stdout.buffer.write(line.encode()); sys.stdout.flush()
        log.write(line.encode())

    stdin = sys.stdin.fileno()
    saved = termios.tcgetattr(stdin) if os.isatty(stdin) else None
    if saved:
        tty.setraw(stdin)
    note(f"logging to {os.path.abspath(args.log)}, input FIFO {args.fifo}  (Ctrl-] quits)")
    try:
        while True:
            note("waiting for the board (power it on now if it is off) ...")
            port = None
            while port is None:
                port = find_port(args.port)
                if port is None:
                    r, _, _ = select.select([stdin, fifo_r], [], [], 0.3)
                    if stdin in r and QUIT in os.read(stdin, 64):
                        return
                    if fifo_r in r:
                        os.read(fifo_r, 4096)  # board absent: drop
            try:
                fd = open_port(port)
            except OSError as e:
                note(f"cannot open {port}: {e}; retrying")
                time.sleep(1)
                continue
            note(f"connected: {port}")
            try:
                while True:
                    r, _, _ = select.select([fd, stdin, fifo_r], [], [], 1.0)
                    if fd in r:
                        data = os.read(fd, 4096)
                        if not data:
                            raise OSError("device closed")
                        sys.stdout.buffer.write(data); sys.stdout.flush()
                        log.write(data)
                    if stdin in r:
                        keys = os.read(stdin, 64)
                        if QUIT in keys:
                            return
                        os.write(fd, keys)
                    if fifo_r in r:
                        os.write(fd, os.read(fifo_r, 4096))
                    if not os.path.exists(port):
                        raise OSError("device removed")
            except OSError as e:
                note(f"disconnected ({e})")
            finally:
                try:
                    os.close(fd)
                except OSError:
                    pass
            time.sleep(0.3)
    finally:
        if saved:
            termios.tcsetattr(stdin, termios.TCSADRAIN, saved)
        print()


if __name__ == "__main__":
    main()
