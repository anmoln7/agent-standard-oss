---
module: bin
tags: [bash, portability, linux, macos, parameter-expansion, crew]
problem_type: gotcha
date: 2026-12-24
---

## Problem

`crew` escaped a multi-line objective with `${obj//"$bs"/$bs$bs}`. It worked on macOS and
lost the backslashes on Linux, so CI failed on a change that passed every local gate.

## Cause

macOS ships bash 3.2. From 5.2, bash gives `&` and backslash a special meaning in the
replacement half of `${var//pattern/replacement}`, so two backslashes come out as one.

## Fix

Use `sed` or `awk` when the replacement contains a backslash or `&`. Before pushing a
change to string handling or parallel code in `bin/`, run the suite on Linux too:

```bash
docker run --rm -v "$PWD":/src:ro -e LANG=C.UTF-8 ubuntu:24.04 bash -c \
  'apt-get update -qq && apt-get install -y -qq git jq npm >/dev/null; cp -r /src /r; cd /r; tests/run-tests.sh'
```
