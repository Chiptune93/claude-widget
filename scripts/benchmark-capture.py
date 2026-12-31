#!/usr/bin/env python3
"""Measure tmux transport only on an isolated, disposable server.

Never connects to a user's tmux socket or reads real terminal content.
Results exclude application parsing, hook latency and WSL process startup.
"""
import argparse
import json
import math
import os
import platform
import select
import shutil
import statistics
import subprocess
import tempfile
import time
import uuid
from datetime import datetime, timezone
from pathlib import Path


class ControlClient:
    def __init__(self, command):
        self.process = subprocess.Popen(
            command + ['-C', 'attach-session', '-t', 'benchmark', '-f', 'no-output'],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
        )
        self.buffer = b''

    def request(self, arguments):
        marker = 'benchmark_' + uuid.uuid4().hex
        # Semicolon arguments delimit commands; all other values are literals.
        line = ' '.join(';' if value == ';' else "'" + value.replace("'", "'\\''") + "'" for value in arguments)
        self.process.stdin.write((line + '; display-message -p ' + marker + '\n').encode())
        self.process.stdin.flush()
        deadline = time.monotonic() + 5
        seen = False
        previous = b''
        while time.monotonic() < deadline:
            if b'\n' not in self.buffer:
                ready, _, _ = select.select([self.process.stdout], [], [], max(0, deadline - time.monotonic()))
                if not ready:
                    break
                chunk = os.read(self.process.stdout.fileno(), 65536)
                if not chunk:
                    raise RuntimeError('Control client exited before completing a command')
                self.buffer += chunk
            while b'\n' in self.buffer:
                record, self.buffer = self.buffer.split(b'\n', 1)
                if record.startswith(b'%error '):
                    raise RuntimeError('Control command failed: ' + previous.decode(errors='replace'))
                if record == marker.encode():
                    seen = True
                if seen and record.startswith(b'%end '):
                    return
                previous = record
        raise TimeoutError('Control response timed out')

    def close(self):
        if self.process.poll() is None:
            self.process.terminate()
        try:
            self.process.wait(timeout=3)
        except subprocess.TimeoutExpired:
            self.process.kill()
            self.process.wait()
        self.process.stdin.close()
        self.process.stdout.close()


def distribution(samples):
    ordered = sorted(samples)
    return {
        'median_ms': round(statistics.median(samples), 3),
        'p95_ms': round(ordered[math.ceil(len(ordered) * 0.95) - 1], 3),
    }


def benchmark(tmux, pane_count, iterations):
    with tempfile.TemporaryDirectory(prefix='cw-capture-') as directory:
        command = [tmux, '-S', str(Path(directory) / 'socket'), '-f', '/dev/null']
        environment = {key: value for key, value in os.environ.items() if key not in ('TMUX', 'TMUX_PANE')}

        def run(arguments):
            return subprocess.run(command + arguments, env=environment, check=True,
                                  capture_output=True, text=True, timeout=5).stdout

        control = None
        try:
            run(['new-session', '-d', '-s', 'benchmark', '-x', '120', '-y', '40', '/bin/cat'])
            for _ in range(pane_count - 1):
                run(['new-window', '-d', '-t', 'benchmark', '/bin/cat'])
            panes = run(['list-panes', '-a', '-F', '#{pane_id}']).splitlines()
            listing = ['list-panes', '-a', '-F', '#{pane_id}:#{session_name}:#{pane_current_path}']
            captures = []
            for pane in panes:
                if captures:
                    captures.append(';')
                captures += ['display-message', '-p', 'boundary_' + pane,
                             ';', 'capture-pane', '-p', '-t', pane]
            control = ControlClient(command)
            samples = {'spawn_batch': [], 'persistent_control': []}
            for iteration in range(iterations + 3):
                # Alternate order to avoid favoring the second path's warm caches.
                methods = [('spawn_batch', run), ('persistent_control', control.request)]
                if iteration % 2:
                    methods.reverse()
                for name, request in methods:
                    start = time.perf_counter()
                    request(listing)
                    request(captures)
                    elapsed = (time.perf_counter() - start) * 1000
                    if iteration >= 3:
                        samples[name].append(elapsed)
            return {'panes': len(panes), 'iterations': iterations,
                    **{name: distribution(values) for name, values in samples.items()},
                    'spawned_clients_per_scan': {'spawn_batch': 2, 'persistent_control': 0}}
        finally:
            if control:
                control.close()
            subprocess.run(command + ['kill-server'], env=environment, capture_output=True, timeout=5)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--iterations', type=int, default=30)
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    if not 5 <= args.iterations <= 1000:
        parser.error('--iterations must be between 5 and 1000')
    tmux = shutil.which('tmux')
    if not tmux:
        parser.error('tmux is required')
    result = {
        'measured_at': datetime.now(timezone.utc).isoformat(),
        'platform': platform.system() + ' ' + platform.release(),
        'tmux': subprocess.check_output([tmux, '-V'], text=True).strip(),
        'scope': 'Isolated empty panes; transport only; excludes app parser, hooks and WSL startup',
        'results': [benchmark(tmux, panes, args.iterations) for panes in (1, 4, 12)],
    }
    rendered = json.dumps(result, ensure_ascii=False, indent=2) + '\n'
    if args.output:
        args.output.write_text(rendered, encoding='utf-8')
    print(rendered, end='')


if __name__ == '__main__':
    main()
