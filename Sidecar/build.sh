#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
swiftc -O -module-cache-path /tmp/relay-swift-cache Engine.swift History.swift Quota.swift Sidecar/Relay.swift -o Sidecar/relay-agent
codesign --force --sign - Sidecar/relay-agent
