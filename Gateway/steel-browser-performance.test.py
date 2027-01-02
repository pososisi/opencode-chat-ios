"""Prevent regression to unbounded frame decode and round-trip tap waits."""
from pathlib import Path
root=Path(__file__).resolve().parents[1]
file=(root/"Sources/Views/SteelManualBrowser.swift").read_text()
buffer=(root/"Sources/Models/SteelFrameBackpressure.swift").read_text()
assert 'receiver = Task.detached(priority: .userInitiated)' in file
assert 'SteelIncoming.parse(wire)' in file
assert 'try await ws.send(ack)' in file
assert 'private actor SteelFrameDecoder' in file and 'kCGImageSourceShouldCacheImmediately: true' in file
assert 'CGImageSourceCreateThumbnailAtIndex' in file
assert 'frameBuffer.offer(packet)' in file and 'frameBuffer.take()' in file
assert 'let newest = frameBuffer.take()' in file and 'await decoder.decode(encoded)' in file
assert 'frameEpoch == epoch' in file and 'currentFrame = nil' in file
assert 'maximumFPS: Double = 20' in buffer and 'newest = frame' in buffer
assert 'if image == nil || previous != frame.size { image = frame }' in file
assert 'framePublisher.send(frame)' in file and 'framePublisher.sink' in file
assert 'browser.currentFrame ?? image' in file
assert 'try await SteelOrderedInput.writePair(downWire, upWire)' in file
assert 'if result.1 { clearHeldMouse() }' in file
assert 'guard result.0 && result.1' in file
assert 'clickPending.removeValue(forKey:id)?(false)' in file
assert 'let oldClicks = clickPending' in file
assert 'try await self.clickPair(point, button:' in file
assert 'for _ in 0..<3 where abs(x) + abs(y)' not in file
assert 'checkedRevision == geometryRevision' in file
assert 'if viewport != .zero { viewport = .zero }' in file
assert 'frameSeedTask = Task' in file and 'if currentFrame != nil { break }' in file
print('Steel browser performance: detached parse, immediate ordered ACK, bounded decoder/pacing, direct surface, click pair/release safety and metrics fence')
