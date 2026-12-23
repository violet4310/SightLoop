#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build dist
swiftc -swift-version 6 -parse-as-library -package-name SightLoop \
  -module-cache-path .build/modules Sources/LoopCore/*.swift Examples/LiveDemo.swift -o .build/live-demo
exec .build/live-demo
