#!/usr/bin/env python3
"""Prints each failed test in the given .xcresult bundles, with its message and
source line. CI runs xcodebuild with -quiet, which leaves those out of the log.

Usage: tools/show-test-failures.py BUNDLE...
"""
import json
import subprocess
import sys


def results(*args):
    command = ["xcrun", "xcresulttool", "get", "test-results", *args]
    return json.loads(subprocess.run(command, check=True, capture_output=True).stdout)


def locations(node):
    """Every "File.swift:12" anywhere in a test's details."""
    if isinstance(node, dict):
        where = node.get("sourceLocation")
        if where:
            yield f"{where['filePath'].rsplit('/', 1)[-1]}:{where['lineNumber']}"
        node = list(node.values())
    if isinstance(node, list):
        for child in node:
            yield from locations(child)


for bundle in sys.argv[1:]:
    try:
        for failure in results("summary", "--path", bundle).get("testFailures", []):
            details = results("test-details", "--path", bundle,
                              "--test-id", failure["testIdentifierString"])
            where = ", ".join(dict.fromkeys(locations(details)))
            print(f"{failure['testName']}: {failure['failureText']} ({where})")
    except (OSError, subprocess.CalledProcessError, ValueError, KeyError) as error:
        print(f"Couldn't read {bundle}: {error!r}")
