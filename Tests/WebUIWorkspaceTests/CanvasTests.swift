import Testing
import Foundation
import WebUICanvas
import WebUIWire

// the canvas leaf's suite (D7).
//
// five suites, one per promise the slice makes: the flat value sizes, the
// quadtree's marquee on 10k nodes, the display list's byte layout, the
// camera's focal zoom, and the two resource ceilings' exact accounting.
//
// the marquee test is a *gate*, not a benchmark: it measures the best of
// seven runs so a scheduler hiccup cannot fail the build, and it asserts the
// hit count before the time so a fast-but-wrong index cannot pass.

// MARK: - geometry

@Suite struct GeometryLayoutTests {

	// the four values S1 measured, plus the point/size pair the camera uses.
	// a `@frozen` struct of fixed-width scalars has size == stride, so the
	// wire size and the memory size are the same number.
	@Test func flatValueSizes() {
		#expect(MemoryLayout<PointF>.size == 8)
		#expect(MemoryLayout<PointF>.stride == 8)
		#expect(MemoryLayout<SizeF>.size == 8)
		#expect(MemoryLayout<SizeF>.stride == 8)
		#expect(MemoryLayout<RectF>.size == 16)
		#expect(MemoryLayout<RectF>.stride == 16)
		#expect(MemoryLayout<RGBA8>.size == 4)
		#expect(MemoryLayout<RGBA8>.stride == 4)
		#expect(MemoryLayout<AffineTransform2D>.size == 24)
		#expect(MemoryLayout<AffineTransform2D>.stride == 24)
	}

	@Test func rectPredicates() {
		let rect = RectF(x: 10, y: 20, width: 30, height: 40)
		#expect(rect.minX == 10)
		#expect(rect.maxX == 40)
		#expect(rect.minY == 20)
		#expect(rect.maxY == 60)
		#expect(!rect.isEmpty)
		#expect(rect.contains(PointF(x: 10, y: 20)))
		// half-open: the max edge is outside
		#expect(!rect.contains(PointF(x: 40, y: 60)))
		#expect(rect.contains(RectF(x: 10, y: 20, width: 30, height: 40)))
		#expect(!rect.contains(RectF(x: 5, y: 20, width: 30, height: 40)))
		#expect(rect.intersects(RectF(x: 39, y: 59, width: 10, height: 10)))
		// touching corner only: no positive-area overlap
		#expect(!rect.intersects(RectF(x: 40, y: 60, width: 10, height: 10)))
		#expect(rect.intersection(RectF(x: 20, y: 30, width: 100, height: 100))
			== RectF(x: 20, y: 30, width: 20, height: 30))
		#expect(rect.intersection(RectF(x: 100, y: 100, width: 1, height: 1)).isEmpty)
		#expect(rect.union(RectF(x: 0, y: 0, width: 10, height: 10))
			== RectF(x: 0, y: 0, width: 40, height: 60))
		#expect(rect.insetBy(dx: 100, dy: 100).isEmpty)
		#expect(rect.offsetBy(dx: 5, dy: 5) == RectF(x: 15, y: 25, width: 30, height: 40))
		#expect(RectF.zero.isEmpty)
		#expect(RectF(x: 0, y: 0, width: -1, height: 10).isEmpty)
	}

	@Test func affineMapsPoints() {
		let translate = AffineTransform2D.translation(x: 10, y: 20)
		#expect(translate.applying(to: PointF(x: 1, y: 2)) == PointF(x: 11, y: 22))
		let scale = AffineTransform2D.scale(x: 2, y: 3)
		#expect(scale.applying(to: PointF(x: 4, y: 5)) == PointF(x: 8, y: 15))
		// self × other: scale first, then translate
		let composed = translate.concatenating(scale)
		#expect(composed.applying(to: PointF(x: 4, y: 5)) == PointF(x: 18, y: 35))
		#expect(!composed.isIdentity)
		#expect(AffineTransform2D.identity.isIdentity)
		#expect(AffineTransform2D.identity.inverted()?.isIdentity == true)
		#expect(AffineTransform2D(a: 0, b: 0, c: 0, d: 0, tx: 0, ty: 0).inverted() == nil)
		guard let inverse = composed.inverted() else {
			Issue.record("an invertible transform reported no inverse")
			return
		}
		let roundTrip = inverse.applying(to: composed.applying(to: PointF(x: 7, y: 9)))
		#expect(abs(roundTrip.x - 7) < 1e-5)
		#expect(abs(roundTrip.y - 9) < 1e-5)
		#expect(composed.transformed(RectF(x: 0, y: 0, width: 2, height: 3))
			== RectF(x: 10, y: 20, width: 4, height: 9))
	}

	@Test func rotationMatchesLibm() {
		for degrees in stride(from: -180.0, through: 180.0, by: 15.0) {
			let radians = Float(degrees * Double.pi / 180)
			let rotation = AffineTransform2D.rotation(radians: radians)
			let referenceCos = cos(Double(radians))
			let referenceSin = sin(Double(radians))
			#expect(abs(Double(rotation.a) - referenceCos) < 1e-5)
			#expect(abs(Double(rotation.b) - referenceSin) < 1e-5)
			#expect(abs(Double(rotation.c) + referenceSin) < 1e-5)
			#expect(abs(Double(rotation.d) - referenceCos) < 1e-5)
		}
	}
}

// MARK: - spatial index

@Suite struct SpatialIndexTests {

	@Test func insertQueryRemove() {
		var index = SpatialIndex()
		#expect(index.insert(id: 1, rect: RectF(x: 0, y: 0, width: 10, height: 10)) == true)
		#expect(index.insert(id: 2, rect: RectF(x: 20, y: 20, width: 10, height: 10)) == true)
		#expect(index.insert(id: 3, rect: RectF(x: 40, y: 40, width: 10, height: 10)) == true)
		#expect(index.count == 3)
		#expect(index.query(RectF(x: 5, y: 5, width: 20, height: 20)) == [1, 2])
		#expect(index.remove(id: 2) == true)
		#expect(index.count == 2)
		#expect(index.query(RectF(x: 5, y: 5, width: 20, height: 20)) == [1])
		#expect(index.remove(id: 2) == false)
		#expect(index.contains(id: 1))
		#expect(index.rect(for: 3) == RectF(x: 40, y: 40, width: 10, height: 10))
		index.removeAll()
		#expect(index.isEmpty)
		#expect(index.query(RectF(x: 0, y: 0, width: 100, height: 100)).isEmpty)
	}

	@Test func marqueeModes() {
		var index = SpatialIndex()
		index.insert(id: 1, rect: RectF(x: 0, y: 0, width: 8, height: 8))
		index.insert(id: 2, rect: RectF(x: 20, y: 20, width: 8, height: 8))
		let marquee = RectF(x: 0, y: 0, width: 5, height: 5)
		#expect(index.queryMarquee(marquee, mode: .intersects) == [1])
		#expect(index.queryMarquee(marquee, mode: .contains) == [])
		let enclosing = RectF(x: -1, y: -1, width: 30, height: 30)
		#expect(index.queryMarquee(enclosing, mode: .contains) == [1, 2])
		#expect(index.queryMarquee(.zero).isEmpty)
	}

	@Test func insertReplacesSameID() {
		var index = SpatialIndex()
		index.insert(id: 7, rect: RectF(x: 0, y: 0, width: 10, height: 10))
		index.insert(id: 7, rect: RectF(x: 100, y: 100, width: 10, height: 10))
		#expect(index.count == 1)
		#expect(index.query(RectF(x: 0, y: 0, width: 10, height: 10)).isEmpty)
		#expect(index.query(RectF(x: 100, y: 100, width: 10, height: 10)) == [7])
		#expect(index.rect(for: 7) == RectF(x: 100, y: 100, width: 10, height: 10))
	}

	@Test func growsWhenRectEscapesRoot() {
		var index = SpatialIndex()
		index.insert(id: 1, rect: RectF(x: -10_000_000, y: -10_000_000, width: 4, height: 4))
		index.insert(id: 2, rect: RectF(x: 10_000_000, y: 10_000_000, width: 4, height: 4))
		#expect(index.count == 2)
		#expect(index.query(RectF(x: -10_000_001, y: -10_000_001, width: 8, height: 8)) == [1])
		#expect(index.query(RectF(x: 9_999_999, y: 9_999_999, width: 8, height: 8)) == [2])
		#expect(index.bounds.contains(RectF(x: -10_000_000, y: -10_000_000, width: 4, height: 4)))
		#expect(index.bounds.contains(RectF(x: 10_000_000, y: 10_000_000, width: 4, height: 4)))
	}

	@Test func emptyRectsAreRefused() {
		var index = SpatialIndex()
		#expect(index.insert(id: 1, rect: RectF(x: 0, y: 0, width: 0, height: 10)) == false)
		#expect(index.insert(id: 2, rect: RectF(x: 0, y: 0, width: -5, height: 10)) == false)
		#expect(index.isEmpty)
	}

	// the slice's gate: 10k nodes, a 100×100 marquee, best of seven runs.
	@Test func marqueeOnTenThousandNodesIsUnderHalfAMillisecond() {
		var index = SpatialIndex()
		for row in 0..<100 {
			for column in 0..<100 {
				let id = UInt32(row * 100 + column + 1)
				index.insert(id: id,
							 rect: RectF(x: Float(column) * 10, y: Float(row) * 10,
										 width: 8, height: 8))
			}
		}
		#expect(index.count == 10_000)
		let marquee = RectF(x: 200, y: 200, width: 100, height: 100)
		// correctness first: 10 columns × 10 rows of 8×8 rects at 10 px pitch
		#expect(index.queryMarquee(marquee).count == 100)
		let clock = ContinuousClock()
		var best = Double.infinity
		for _ in 0..<7 {
			let start = clock.now
			let hits = index.queryMarquee(marquee)
			let elapsed = clock.now - start
			let milliseconds = Double(elapsed.components.seconds) * 1_000
				+ Double(elapsed.components.attoseconds) / 1e15
			#expect(hits.count == 100)
			if milliseconds < best { best = milliseconds }
		}
		print("D7 marquee 10k nodes: best \(best) ms")
		#expect(best < 0.5)
	}
}

// MARK: - display list

@Suite struct DisplayListTests {

	private func bytes(_ encoder: DisplayListEncoder, _ range: Range<Int>) -> [UInt8] {
		Array(encoder.bytes[range])
	}

	@Test func displayListBinaryLayout() {
		var encoder = DisplayListEncoder()
		#expect(encoder.bytes == DisplayListEncoder.header)
		#expect(encoder.byteCount == 8)
		encoder.save()
		encoder.setTransform(.identity)
		encoder.clipRect(RectF(x: 1, y: 2, width: 3, height: 4))
		encoder.fillRect(RectF(x: 0, y: 0, width: 10, height: 10),
						 color: RGBA8(r: 255, g: 0, b: 0, a: 255))
		encoder.drawImage(7, src: RectF(x: 0, y: 0, width: 1, height: 1),
						  dst: RectF(x: 2, y: 3, width: 4, height: 5))
		encoder.finish()
		// 8 header + 1 save + 25 transform + 17 clip + 21 fill + 37 image + 1 end
		#expect(encoder.byteCount == 110)
		#expect(bytes(encoder, 0..<8) == DisplayListEncoder.header)
		#expect(bytes(encoder, 8..<9) == [0x01])
		#expect(bytes(encoder, 9..<10) == [0x03])
		// identity: a = 1, b = 0, c = 0, d = 1, tx = 0, ty = 0
		#expect(bytes(encoder, 10..<14) == [0x00, 0x00, 0x80, 0x3F])
		#expect(bytes(encoder, 14..<18) == [0x00, 0x00, 0x00, 0x00])
		#expect(bytes(encoder, 18..<22) == [0x00, 0x00, 0x00, 0x00])
		#expect(bytes(encoder, 22..<26) == [0x00, 0x00, 0x80, 0x3F])
		#expect(bytes(encoder, 34..<35) == [0x04])
		#expect(bytes(encoder, 35..<39) == [0x00, 0x00, 0x80, 0x3F])  // x = 1
		#expect(bytes(encoder, 39..<43) == [0x00, 0x00, 0x00, 0x40])  // y = 2
		#expect(bytes(encoder, 43..<47) == [0x00, 0x00, 0x40, 0x40])  // width = 3
		#expect(bytes(encoder, 47..<51) == [0x00, 0x00, 0x80, 0x40])  // height = 4
		#expect(bytes(encoder, 51..<52) == [0x05])
		#expect(bytes(encoder, 60..<64) == [0x00, 0x00, 0x20, 0x41])  // width = 10
		#expect(bytes(encoder, 64..<68) == [0x00, 0x00, 0x20, 0x41])  // height = 10
		#expect(bytes(encoder, 68..<72) == [0xFF, 0x00, 0x00, 0xFF])
		#expect(bytes(encoder, 72..<73) == [0x06])
		#expect(bytes(encoder, 73..<77) == [0x07, 0x00, 0x00, 0x00])
		#expect(bytes(encoder, 109..<110) == [0x00])
		#expect(encoder.isFinished)
		encoder.finish()
		#expect(encoder.byteCount == 110)
		encoder.reset()
		#expect(encoder.bytes == DisplayListEncoder.header)
		#expect(!encoder.isFinished)
	}

	@Test func transformPayloadIsLittleEndian() {
		var encoder = DisplayListEncoder()
		encoder.setTransform(AffineTransform2D(a: 1, b: 2, c: 3, d: 4, tx: 5, ty: 6))
		#expect(encoder.byteCount == 8 + 1 + 24)
		#expect(bytes(encoder, 9..<33) == [
			0x00, 0x00, 0x80, 0x3F,  // 1
			0x00, 0x00, 0x00, 0x40,  // 2
			0x00, 0x00, 0x40, 0x40,  // 3
			0x00, 0x00, 0x80, 0x40,  // 4
			0x00, 0x00, 0xA0, 0x40,  // 5
			0x00, 0x00, 0xC0, 0x40,  // 6
		])
	}

	@Test func recordingContextSequence() {
		var recorder = RecordingGraphicsContext()
		let transform = AffineTransform2D.translation(x: 3, y: 4)
		let clip = RectF(x: 0, y: 0, width: 10, height: 10)
		let fill = RectF(x: 1, y: 2, width: 3, height: 4)
		let color = RGBA8(r: 10, g: 20, b: 30, a: 255)
		recorder.save()
		recorder.setTransform(transform)
		recorder.clipRect(clip)
		recorder.fillRect(fill, color: color)
		recorder.drawImage(9, src: fill, dst: clip)
		recorder.restore()
		#expect(recorder.primitives == [
			.save,
			.setTransform(transform),
			.clipRect(clip),
			.fillRect(fill, color),
			.drawImage(imageID: 9, src: fill, dst: clip),
			.restore,
		])
		recorder.reset()
		#expect(recorder.primitives.isEmpty)
	}

	@Test func webGL2StreamHeader() {
		var encoder = WebGL2Encoder()
		#expect(encoder.bytes == WebGL2Encoder.header)
		#expect(bytes(encoder, 0..<4) == [0x57, 0x47, 0x4C, 0x32])  // "WGL2"
		#expect(encoder.bytes[4] == 1)  // version
		#expect(encoder.bytes[5] == 1)  // instanced flag
		encoder.save()
		encoder.fillRect(RectF(x: 0, y: 0, width: 2, height: 2), color: .white)
		encoder.drawImage(1, src: .zero, dst: .zero)
		encoder.finish()
		// 8 header + 1 push + 21 quad + 37 textured quad + 1 end
		#expect(encoder.byteCount == 68)
		#expect(bytes(encoder, 8..<9) == [0x10])
		#expect(bytes(encoder, 9..<10) == [0x14])
		#expect(bytes(encoder, 26..<30) == [0xFF, 0xFF, 0xFF, 0xFF])
		#expect(bytes(encoder, 30..<31) == [0x15])
		#expect(bytes(encoder, 67..<68) == [0x00])
	}

	private func bytes(_ encoder: WebGL2Encoder, _ range: Range<Int>) -> [UInt8] {
		Array(encoder.bytes[range])
	}
}

// MARK: - camera

@Suite struct CanvasCameraTests {

	@Test func focalZoomKeepsTheWorldPoint() {
		var camera = CanvasCamera(viewport: SizeF(width: 800, height: 600), zoom: 1, dpr: 2)
		let focal = PointF(x: 400, y: 300)
		let before = camera.worldPoint(fromView: focal)
		camera.setZoom(4, focalPoint: focal)
		let after = camera.worldPoint(fromView: focal)
		#expect(abs(before.x - after.x) < 1e-3)
		#expect(abs(before.y - after.y) < 1e-3)
		#expect(camera.zoom == 4)
		#expect(camera.scale == 8)
		#expect(camera.transform.a == 8)
		#expect(camera.transform.d == 8)
	}

	@Test func dprAndZoomAreClamped() {
		#expect(CanvasCamera(dpr: 0.25).dpr == 1)
		#expect(CanvasCamera(dpr: 8).dpr == 4)
		var camera = CanvasCamera(dpr: 2)
		camera.setDPR(-3)
		#expect(camera.dpr == 1)
		camera.setDPR(99)
		#expect(camera.dpr == 4)
		#expect(CanvasCamera(zoom: 0).zoom == 0.05)
		#expect(CanvasCamera(zoom: 1_000).zoom == 64)
	}

	@Test func frustumTracksViewportAndZoom() {
		var camera = CanvasCamera(viewport: SizeF(width: 800, height: 600),
								  zoom: 2, dpr: 2, offset: PointF(x: 10, y: 20))
		#expect(camera.frustum == RectF(x: 10, y: 20, width: 200, height: 150))
		camera.pan(byView: PointF(x: 100, y: 50))
		#expect(camera.offset == PointF(x: -15, y: 7.5))
		camera.setViewport(SizeF(width: 1_600, height: 1_200))
		#expect(camera.frustum.width == 400)
		#expect(camera.frustum.height == 300)
	}

	@Test func viewAndWorldRoundTrip() {
		var camera = CanvasCamera(viewport: SizeF(width: 640, height: 480),
								  zoom: 1.5, dpr: 2, offset: PointF(x: -30, y: 12))
		let world = PointF(x: 123.5, y: -47.25)
		let view = camera.viewPoint(fromWorld: world)
		let back = camera.worldPoint(fromView: view)
		#expect(abs(back.x - world.x) < 1e-3)
		#expect(abs(back.y - world.y) < 1e-3)
		camera.center(on: world)
		let centered = camera.worldPoint(fromView: camera.viewCenter)
		#expect(abs(centered.x - world.x) < 1e-3)
		#expect(abs(centered.y - world.y) < 1e-3)
	}
}

// MARK: - resource budgets

@Suite struct ResourceBudgetTests {

	@Test func bitmapLRUIsStrictlyCappedAtThirtyTwoMiB() {
		var cache = BitmapLRU()
		#expect(BitmapLRU.byteCap == 33_554_432)
		let eightMiB = 8 * 1024 * 1024
		for id in UInt32(1)...4 {
			#expect(cache.insert(kind: .image, id: id, byteCount: eightMiB) == true)
		}
		#expect(cache.count == 4)
		#expect(cache.totalBytes == 33_554_432)
		#expect(cache.totalBytes == BitmapLRU.byteCap)
		#expect(cache.isWithinCap)
		#expect(cache.evictedIDs.isEmpty)
		#expect(cache.releaseCount == 0)
		// one byte past the cap evicts exactly the oldest 8 MiB entry
		#expect(cache.insert(kind: .image, id: 5, byteCount: 1) == true)
		#expect(cache.totalBytes == 25_165_825)
		#expect(cache.evictedIDs == [1])
		#expect(cache.releaseCount == 1)
		#expect(cache.contains(id: 1) == false)
		#expect(cache.isWithinCap)
	}

	@Test func bitmapLRUEvictsTheLeastRecentlyUsed() {
		var cache = BitmapLRU()
		let eightMiB = 8 * 1024 * 1024
		for id in UInt32(1)...4 {
			cache.insert(kind: .image, id: id, byteCount: eightMiB)
		}
		#expect(cache.touch(id: 2) == true)
		#expect(cache.insert(kind: .image, id: 5, byteCount: eightMiB) == true)
		#expect(cache.evictedIDs == [1])
		#expect(cache.contains(id: 2))
		#expect(cache.contains(id: 1) == false)
		#expect(cache.totalBytes == 33_554_432)
	}

	@Test func bitmapLRUEvictsUntilBelowTheCap() {
		var cache = BitmapLRU()
		let twelveMiB = 12 * 1024 * 1024
		cache.insert(kind: .image, id: 1, byteCount: twelveMiB)
		cache.insert(kind: .image, id: 2, byteCount: twelveMiB)
		cache.insert(kind: .image, id: 3, byteCount: twelveMiB)
		#expect(cache.evictedIDs == [1])
		#expect(cache.totalBytes == 25_165_824)
		#expect(cache.count == 2)
		#expect(cache.isWithinCap)
	}

	@Test func bitmapLRURejectsAnOversizedBitmap() {
		var cache = BitmapLRU()
		#expect(cache.insert(kind: .image, id: 1, byteCount: BitmapLRU.byteCap + 1) == false)
		#expect(cache.isEmpty)
		#expect(cache.totalBytes == 0)
		#expect(cache.releaseCount == 0)
		let handle = BrowserHandle(kind: .image, id: 2)
		#expect(cache.insert(handle, byteCount: BitmapLRU.byteCap + 1) == false)
		#expect(cache.releaseCount == 1)
		#expect(cache.isEmpty)
	}

	@Test func bitmapLRUAcceptsExactlyTheCap() {
		var cache = BitmapLRU()
		#expect(cache.insert(kind: .image, id: 1, byteCount: BitmapLRU.byteCap) == true)
		#expect(cache.totalBytes == BitmapLRU.byteCap)
		#expect(cache.isWithinCap)
		#expect(cache.insert(kind: .image, id: 2, byteCount: 1) == true)
		#expect(cache.evictedIDs == [1])
		#expect(cache.totalBytes == 1)
	}

	@Test func bitmapLRUReWeightsAnExistingID() {
		var cache = BitmapLRU()
		cache.insert(kind: .image, id: 1, byteCount: 1_000)
		cache.insert(kind: .image, id: 1, byteCount: 2_000)
		#expect(cache.count == 1)
		#expect(cache.totalBytes == 2_000)
		#expect(cache.releaseCount == 0)
	}

	@Test func bitmapLRURemoveReleasesTheHandle() {
		var cache = BitmapLRU()
		cache.insert(kind: .image, id: 1, byteCount: 1_000)
		#expect(cache.remove(id: 1) == true)
		#expect(cache.isEmpty)
		#expect(cache.totalBytes == 0)
		#expect(cache.releaseCount == 1)
		#expect(cache.remove(id: 1) == false)
	}

	@Test func tilePoolCapsAtSixteenTiles() {
		var pool = TilePool()
		#expect(TilePool.capacity == 16)
		#expect(TilePool.tileByteCount == 1_048_576)
		#expect(TilePool.byteCap == 16_777_216)
		for x in Int32(0)..<16 {
			let tile = pool.acquire(TileKey(x: x, y: 0))
			#expect(tile.slot == Int(x))
		}
		#expect(pool.count == 16)
		#expect(pool.totalBytes == 16_777_216)
		#expect(pool.isWithinCap)
		let seventeenth = pool.acquire(TileKey(x: 16, y: 0))
		#expect(pool.count == 16)
		#expect(pool.evictedKeys == [TileKey(x: 0, y: 0)])
		#expect(pool.tile(for: TileKey(x: 0, y: 0)) == nil)
		#expect(seventeenth.slot == 0)
		#expect(pool.isWithinCap)
	}

	@Test func tilePoolPrefersCleanVictims() {
		var pool = TilePool()
		for x in Int32(0)..<16 {
			pool.acquire(TileKey(x: x, y: 0))
		}
		#expect(pool.markDirty(TileKey(x: 0, y: 0)) == true)
		pool.acquire(TileKey(x: 16, y: 0))
		#expect(pool.evictedKeys == [TileKey(x: 1, y: 0)])
		#expect(pool.tile(for: TileKey(x: 0, y: 0))?.isDirty == true)
	}

	@Test func tilePoolEvictsDirtyTilesWhenAllAreDirty() {
		var pool = TilePool()
		for x in Int32(0)..<16 {
			pool.acquire(TileKey(x: x, y: 0))
			pool.markDirty(TileKey(x: x, y: 0))
		}
		pool.acquire(TileKey(x: 16, y: 0))
		#expect(pool.evictedKeys == [TileKey(x: 0, y: 0)])
		#expect(pool.count == 16)
	}

	@Test func tilePoolTouchKeepsATileResident() {
		var pool = TilePool()
		for x in Int32(0)..<16 {
			pool.acquire(TileKey(x: x, y: 0))
		}
		pool.acquire(TileKey(x: 0, y: 0))
		pool.acquire(TileKey(x: 16, y: 0))
		#expect(pool.evictedKeys == [TileKey(x: 1, y: 0)])
		#expect(pool.tile(for: TileKey(x: 0, y: 0)) != nil)
	}

	@Test func tilePoolMarksAndReleases() {
		var pool = TilePool()
		let key = TileKey(x: 3, y: 4)
		let tile = pool.acquire(key)
		#expect(tile.byteCount == TilePool.tileByteCount)
		#expect(tile.isDirty == false)
		#expect(pool.markDirty(key) == true)
		#expect(pool.tile(for: key)?.isDirty == true)
		#expect(pool.markClean(key) == true)
		#expect(pool.tile(for: key)?.isDirty == false)
		#expect(pool.release(key) == true)
		#expect(pool.count == 0)
		#expect(pool.release(key) == false)
	}
}
