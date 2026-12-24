#!/usr/bin/env python3
"""Prints how long each test in the given .xcresult bundles took, slowest
first. CI runs xcodebuild with -quiet, which leaves the times out of the log,
and ends a UI test that takes too long.

Usage: tools/show-test-times.py BUNDLE...
"""
import json
import subprocess
import sys


def cases(nodes):
    for node in nodes:
        if node.get("nodeType") == "Test Case":
            yield node
        else:
            yield from cases(node.get("children", []))


for bundle in sys.argv[1:]:
    try:
        command = ["xcrun", "xcresulttool", "get", "test-results", "tests", "--path", bundle]
        found = json.loads(subprocess.run(command, check=True, capture_output=True).stdout)
        for case in sorted(cases(found["testNodes"]), key=lambda c: -c.get("durationInSeconds", 0)):
            print(f"{case.get('duration', '?'):>8}  {case['name']}  {case.get('result', '')}")
    except (OSError, subprocess.CalledProcessError, ValueError, KeyError) as error:
        print(f"Couldn't read {bundle}: {error!r}")
