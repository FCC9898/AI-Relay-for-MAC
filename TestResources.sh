#!/bin/bash
# Read-only benchmark. Only aggregate counts/timing are printed.
set -eu
cd "$(dirname "$0")"
work=$(mktemp -d)
cat > "$work/Resource.swift" <<'SWIFT'
import Foundation

@main struct Resource {
    static func main() throws {
        let history = DesktopHistory()
        let threads = try (0...1).flatMap {Array(try history.list($0).prefix(10))}
        guard !threads.isEmpty else {throw HistoryError("No local conversations")}
        print("threads",threads.count)
        let start = ProcessInfo.processInfo.systemUptime
        for _ in 0..<60 {
            #if BATCH
            let sample = DesktopHistory(batch:HistoryBatch())
            #else
            let sample = DesktopHistory()
            #endif
            for thread in threads { _ = try sample.current(thread) }
        }
        let ms = (ProcessInfo.processInfo.systemUptime-start)*1000/60
        var usage = rusage()
        getrusage(RUSAGE_SELF,&usage)
        print("ms/pass",ms,"peak MiB",Double(usage.ru_maxrss)/1048576)
    }
}
SWIFT
for mode in SINGLE BATCH; do
    swiftc -O -D "$mode" -module-cache-path /tmp/relay-swift-cache Engine.swift Quota.swift History.swift "$work/Resource.swift" -o "$work/$mode"
done
for mode in SINGLE BATCH BATCH SINGLE SINGLE BATCH; do
    echo "$mode"
    /usr/bin/time -p "$work/$mode"
done
