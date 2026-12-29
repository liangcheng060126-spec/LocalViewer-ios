import XCTest
@testable import ReaderCore

final class PlaybackRoutingTests: XCTestCase {
    func testBridgeClosedAndOpenRanges() throws { XCTAssertEqual(try PlaybackHTTPRules.range("bytes=0-0", size: 100), 0..<1); XCTAssertEqual(try PlaybackHTTPRules.range("bytes=50-", size: 100), 50..<100) }
    func testBridgeSuffixAndOversizedEnd() throws { XCTAssertEqual(try PlaybackHTTPRules.range("bytes=-20", size: 100), 80..<100); XCTAssertEqual(try PlaybackHTTPRules.range("bytes=10-999", size: 100), 10..<100) }
    func testBridgeRejectsMultipleInvalidAndOverflowRanges() { for header in ["bytes=0-1,3-4", "bytes=100-", "bytes=0-9223372036854775807", "bytes=-0", "bytes=2-1", "items=0-1"] { XCTAssertThrowsError(try PlaybackHTTPRules.range(header, size: 100)) } }
    func testBridgeNoRangeAndForwardGrammar() throws { XCTAssertNil(try PlaybackHTTPRules.range(nil, size: 100)); XCTAssertTrue(PlaybackHTTPRules.validForwardRange("bytes=0-3")); XCTAssertTrue(PlaybackHTTPRules.validForwardRange("bytes=-10")); XCTAssertFalse(PlaybackHTTPRules.validForwardRange("bytes=0-3\r\nX: y")) }
    func testSystemContainers() { for ext in ["mp4", "m4v", "mov", "m3u8", "flac", "mp3", "m4a", "wav"] { XCTAssertEqual(PlaybackRouter.engine(filename: "file." + ext), .system) } }
    func testExtendedVideoContainers() { for ext in ["mkv", "flv", "avi", "ts", "rmvb", "wmv"] { XCTAssertEqual(PlaybackRouter.engine(filename: "file." + ext), .software) } }
    func testExtendedMusicContainers() { for ext in ["ape", "dsf", "dff", "wma", "opus"] { XCTAssertEqual(PlaybackRouter.engine(filename: "file." + ext), .software) } }
    func testCodecRouting() { for codec in ["DTS", "ac3", "ass", "ssa", "pgs"] { XCTAssertEqual(PlaybackRouter.engine(filename: "file.mp4", codecs: [codec]), .software) } }
    func testManualEngineWins() { XCTAssertEqual(PlaybackRouter.engine(filename: "file.mkv", preference: .system), .system); XCTAssertEqual(PlaybackRouter.engine(filename: "file.mp4", preference: .software), .software) }
    func testOneCodecFallbackOnly() { XCTAssertEqual(PlaybackRouter.fallback(from: .system, failure: .codec, preference: .automatic, alreadySwitched: false), .software); XCTAssertNil(PlaybackRouter.fallback(from: .software, failure: .codec, preference: .automatic, alreadySwitched: true)) }
    func testNoNetworkOrManualFallback() { XCTAssertNil(PlaybackRouter.fallback(from: .system, failure: .network, preference: .automatic, alreadySwitched: false)); XCTAssertNil(PlaybackRouter.fallback(from: .system, failure: .codec, preference: .system, alreadySwitched: false)) }
    func testExtendedClassification() { for ext in ["ape", "dsf", "dff", "wma", "alac"] { XCTAssertEqual(MediaKind.classify("x." + ext), .audio) }; XCTAssertEqual(MediaKind.classify("x.rmvb"), .video) }
}
final class PlaybackRetryTests: XCTestCase {
    private func started() -> NetworkPlaybackRetry { var retry = NetworkPlaybackRetry(); XCTAssertTrue(retry.update(failure: .network, now: 10, active: true, playIntent: true)); return retry }
    func testInitialDeadlineAndProbe() { let r = started(); XCTAssertEqual(r.deadline, 190); XCTAssertEqual(r.nextProbe, 13) }
    func testZeroAndThreeSeconds() { var r = started(); XCTAssertEqual(r.tick(now: 10, active: true, playIntent: true, playing: false, idleWithError: true), .wait(3)); XCTAssertEqual(r.tick(now: 13, active: true, playIntent: true, playing: false, idleWithError: true), .prepare) }
    func test179And180Seconds() { var r = started(); XCTAssertEqual(r.tick(now: 189, active: true, playIntent: true, playing: false, idleWithError: false), .wait(1)); XCTAssertEqual(r.tick(now: 190, active: true, playIntent: true, playing: false, idleWithError: false), .pause); XCTAssertNil(r.deadline) }
    func testRepeatedErrorsKeepDeadline() { var r = started(); XCTAssertTrue(r.update(failure: .timeout, now: 189, active: true, playIntent: true)); XCTAssertEqual(r.deadline, 190) }
    func testBufferingKeepsDeadline() { var r = started(); _ = r.tick(now: 13, active: true, playIntent: true, playing: false, idleWithError: false); XCTAssertEqual(r.deadline, 190) }
    func testUserPauseResets() { var r = started(); XCTAssertEqual(r.tick(now: 11, active: true, playIntent: false, playing: false, idleWithError: true), .none); XCTAssertNil(r.deadline) }
    func testSwitchSessionResets() { var r = started(); _ = r.tick(now: 11, active: false, playIntent: true, playing: false, idleWithError: true); XCTAssertNil(r.deadline) }
    func testSuccessfulPlaybackResets() { var r = started(); _ = r.tick(now: 11, active: true, playIntent: true, playing: true, idleWithError: false); XCTAssertNil(r.deadline) }
    func testPermanentFailuresExcluded() { for f in [PlaybackFailure.http, .missing, .permission, .authentication, .range, .codec, .cancelled] { XCTAssertFalse(NetworkPlaybackRetry.retryable(f)) } }
    func testHTTP4xxAnd5xxExcluded() { for status in [400, 401, 403, 404, 408, 429, 500, 502, 503, 599] { var r = started(); XCTAssertFalse(r.update(failure: .network, now: 15, active: true, playIntent: true, httpStatus: status)); XCTAssertNil(r.deadline) } }
    func testManualRetryStartsFreshWindow() { var r = started(); r.reset(); _ = r.update(failure: .timeout, now: 300, active: true, playIntent: true); XCTAssertEqual(r.deadline, 480) }
    func testLateTickCannotExtendWindow() { var r = started(); XCTAssertEqual(r.tick(now: 500, active: true, playIntent: true, playing: false, idleWithError: true), .pause) }
}
final class PlaybackGestureTests: XCTestCase {
    func testDisabledEpisodeSwipe() { XCTAssertFalse(VideoGestureRules.episodeAllowed(mode: .disabled, duration: 10, minutes: 3)) }
    func testShortEpisodeBoundary() { XCTAssertTrue(VideoGestureRules.episodeAllowed(mode: .shortVideos, duration: 180_000, minutes: 3)); XCTAssertFalse(VideoGestureRules.episodeAllowed(mode: .shortVideos, duration: 180_001, minutes: 3)); XCTAssertFalse(VideoGestureRules.episodeAllowed(mode: .shortVideos, duration: 0, minutes: 3)) }
    func testAllEpisodeSwipe() { XCTAssertTrue(VideoGestureRules.episodeAllowed(mode: .all, duration: 0, minutes: 3)) }
    private func drag(_ x: Double, _ dx: Double, _ dy: Double, fingers: Int = 1) -> VideoGestureAction { VideoGestureRules.drag(x: x, dx: dx, dy: dy, fingers: fingers, duration: 60_000, mode: .all, minutes: 3) }
    func testHorizontalWinsAtEdges() { XCTAssertEqual(drag(0.1, 80, 10), .seek) }
    func testBrightnessAndVolume() { XCTAssertEqual(drag(0.1, 0, 80), .brightness); XCTAssertEqual(drag(0.9, 0, 80), .volume) }
    func testCenterEpisodes() { XCTAssertEqual(drag(0.5, 0, -80), .next); XCTAssertEqual(drag(0.5, 0, 80), .previous) }
    func testTwoFingerRotationAndPiP() { XCTAssertEqual(drag(0.1, 0, -80, fingers: 2), .rotate); XCTAssertEqual(drag(0.9, 0, 80, fingers: 2), .pictureInPicture) }
    func testJitterIgnored() { XCTAssertEqual(drag(0.5, 2, 3), .none) }
    func testSeekClampsAndLongWindow() { XCTAssertEqual(VideoGestureRules.seek(position: 0, dx: -300, width: 300, duration: 500_000), 0); XCTAssertEqual(VideoGestureRules.seek(position: 0, dx: 300, width: 300, duration: 2_000_000), 240_000); XCTAssertEqual(VideoGestureRules.seek(position: 100, dx: .infinity, width: 0, duration: 10), 100) }
    func testHoldSafeArea() { XCTAssertFalse(VideoGestureRules.holdAllowed(x: 0.01, y: 0.5, safePercent: 10)); XCTAssertTrue(VideoGestureRules.holdAllowed(x: 0.5, y: 0.5, safePercent: 10)) }
    func testMiniThresholdAndDirection() { XCTAssertEqual(MiniPlayerRules.drag(state: .compact, dx: -31, dy: 0, width: 100), .hidden); XCTAssertEqual(MiniPlayerRules.drag(state: .compact, dx: 31, dy: 0, width: 100), .docked); XCTAssertEqual(MiniPlayerRules.drag(state: .compact, dx: 30, dy: 0, width: 100), .compact) }
    func testMiniExpandAndCollapse() { XCTAssertEqual(MiniPlayerRules.drag(state: .compact, dx: 0, dy: -37, width: 100), .expanded); XCTAssertEqual(MiniPlayerRules.drag(state: .expanded, dx: 0, dy: 37, width: 100), .compact) }
    func testReaderCoexistenceDoesNotMutateSession() { XCTAssertEqual(MiniPlayerRules.readerPlacement(state: .expanded, readerOpen: true, showInReader: true), .docked); XCTAssertEqual(MiniPlayerRules.readerPlacement(state: .compact, readerOpen: true, showInReader: false), .hidden); XCTAssertEqual(MiniPlayerRules.readerPlacement(state: .hidden, readerOpen: false, showInReader: true), .hidden) }
    func testVideoTakesMusicFocusOnlyWhenConfigured() { XCTAssertFalse(PlaybackFocusRules.musicMayPlay(videoActive: true, pauseForVideo: true, background: false, backgroundAllowed: true)); XCTAssertTrue(PlaybackFocusRules.musicMayPlay(videoActive: true, pauseForVideo: false, background: false, backgroundAllowed: true)) }
    func testBackgroundBlocksMusicAndVideoResume() { XCTAssertFalse(PlaybackFocusRules.musicMayPlay(videoActive: false, pauseForVideo: true, background: true, backgroundAllowed: false)); XCTAssertFalse(PlaybackFocusRules.videoMayPlay(background: true, backgroundAllowed: false, pictureInPicture: false)) }
    func testPiPAndBackgroundAudioPermissions() { XCTAssertTrue(PlaybackFocusRules.videoMayPlay(background: true, backgroundAllowed: false, pictureInPicture: true)); XCTAssertTrue(PlaybackFocusRules.musicMayPlay(videoActive: false, pauseForVideo: true, background: true, backgroundAllowed: true)) }
}
final class PlaylistTests: XCTestCase {
    private func parse(_ text: String, _ filename: String = "x.m3u") throws -> ParsedPlaylist { try PlaylistParser.parse(Data(text.utf8), filename: filename) }
    func testM3UTitlesAndComments() throws { let p = try parse("#EXTM3U\n#EXTINF:60,歌曲\n音乐/一.mp3\n#comment\n二.flac\n"); XCTAssertEqual(p.entries.count, 2); XCTAssertEqual(p.entries[0].title, "歌曲"); XCTAssertEqual(p.entries[1].title, "") }
    func testM3U8UTF8BOM() throws { XCTAssertEqual(try parse("\u{feff}#EXTM3U\n中文.mp3", "x.m3u8").entries.first?.path, "中文.mp3") }
    func testHLSNotAQueue() throws { let p = try parse("#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXTINF:6,\nsegment.ts", "x.m3u8"); XCTAssertTrue(p.hls); XCTAssertTrue(p.entries.isEmpty) }
    func testPLSNumberOrdering() throws { let p = try parse("[playlist]\nFile2=b.mp3\nTitle2=B\nFile1=a.mp3\nNumberOfEntries=2", "x.pls"); XCTAssertEqual(p.entries.map(\.path), ["a.mp3", "b.mp3"]); XCTAssertEqual(p.entries[1].title, "B") }
    func testPathTraversalRejected() { for p in ["../x.mp3", "/x.mp3", "C:\\x.mp3", "file:///x.mp3", "javascript:x", "a/../x.mp3"] { XCTAssertThrowsError(try parse(p)) } }
    func testHTTPSReferenceAndBackslash() throws { XCTAssertEqual(try parse("https://example.invalid/a.mp3\na\\b.mp3").entries.map(\.path), ["https://example.invalid/a.mp3", "a/b.mp3"]) }
    func testCredentialsRejected() { XCTAssertThrowsError(try parse("https://user:pass@example.invalid/x.mp3")) }
    func testPlaylistByteBound() { XCTAssertThrowsError(try PlaylistParser.parse(Data(repeating: 65, count: PlaylistParser.maxBytes + 1), filename: "x.m3u")) }
    func testChineseLegacyEncodingWhenAvailable() throws {
        guard let encoding = TextCharset.gb18030.encoding, let data = "#EXTM3U\n音乐.mp3".data(using: encoding) else { throw XCTSkip("GB18030 codec unavailable on this host") }
        XCTAssertEqual(try PlaylistParser.parse(data, filename: "x.m3u", charset: .gb18030).entries.first?.path, "音乐.mp3")
    }
    func testCUEMultipleFilesAndIndex01() throws {
        let p = try parse("TITLE \"专辑\"\nPERFORMER \"艺术家\"\nFILE \"one.flac\" WAVE\n TRACK 01 AUDIO\n TITLE \"一\"\n INDEX 00 00:00:00\n INDEX 01 00:00:00\n TRACK 02 AUDIO\n TITLE \"二\"\n INDEX 01 01:02:37\nFILE \"two.flac\" WAVE\n TRACK 03 AUDIO\n INDEX 01 00:00:00", "x.cue")
        XCTAssertEqual(p.entries.count, 3); XCTAssertEqual(p.entries[0].endMilliseconds, 62_493); XCTAssertEqual(p.entries[1].startMilliseconds, 62_493); XCTAssertNil(p.entries[1].endMilliseconds); XCTAssertEqual(p.entries[2].album, "专辑"); XCTAssertEqual(p.entries[2].artist, "艺术家")
    }
    func testCUEFrameBoundaries() throws { XCTAssertEqual(try CUEParser.milliseconds("00:00:74"), 986); XCTAssertThrowsError(try CUEParser.milliseconds("00:00:75")); XCTAssertThrowsError(try CUEParser.milliseconds("00:60:00")) }
    func testCUEMissingIndexRejected() { XCTAssertThrowsError(try parse("FILE \"a.flac\" WAVE\nTRACK 01 AUDIO", "x.cue")) }
    func testCUENonIncreasingTimesRejected() { XCTAssertThrowsError(try parse("FILE a.flac WAVE\nTRACK 01 AUDIO\nINDEX 01 01:00:00\nTRACK 02 AUDIO\nINDEX 01 00:00:00", "x.cue")) }
    func testCUEPathEscapeRejected() { XCTAssertThrowsError(try parse("FILE \"../a.flac\" WAVE\nTRACK 01 AUDIO\nINDEX 01 00:00:00", "x.cue")) }
}
final class SubtitleTests: XCTestCase {
    private func parse(_ s: String, _ f: String = "x.srt") throws -> SubtitleDocument { try SubtitleParser.parse(Data(s.utf8), filename: f) }
    func testSRTMultilineAndMarkup() throws { let d = try parse("1\n00:00:01,000 --> 00:00:02,500\n<b>你好</b>\nworld\n"); XCTAssertEqual(d.text(at: 1000), "你好\nworld"); XCTAssertEqual(d.text(at: 2500), "") }
    func testVTTSettingsAndCueID() throws { let d = try parse("WEBVTT\n\nid\n00:01.000 --> 00:03.000 align:start\ncaption\n", "x.vtt"); XCTAssertEqual(d.text(at: 2000), "caption") }
    func testVTTNoteWithArrowIgnored() throws { let d = try parse("WEBVTT\n\nNOTE comment\nthis --> is a comment\n\n00:01.000 --> 00:02.000\ncaption", "x.vtt"); XCTAssertEqual(d.text(at: 1500), "caption") }
    func testSubtitleDelayAndEarlyOffset() throws { let d = try parse("00:01.000 --> 00:02.000\ntext"); XCTAssertEqual(d.text(at: 1500, offset: 1000), ""); XCTAssertEqual(d.text(at: 2500, offset: 1000), "text"); XCTAssertEqual(d.text(at: 500, offset: -500), "text") }
    func testBackwardSeekAndOverlap() throws { let d = try parse("00:01.000 --> 00:03.000\none\n\n00:02.000 --> 00:04.000\ntwo\n"); XCTAssertEqual(d.text(at: 2500), "one\ntwo"); XCTAssertEqual(d.text(at: 1000), "one") }
    func testASSDialogueCommaAndOverrides() throws { let d = try parse("[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\nDialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,{\\i1}Hello, world\\N你好", "x.ass"); XCTAssertEqual(d.text(at: 1200), "Hello, world\n你好") }
    func testInvalidTimesRejected() { for t in ["00:99.000", "00:NaN", "-1:00:00", "00:00:60.000"] { XCTAssertThrowsError(try SubtitleParser.timestamp(t)) } }
    func testReversedCueRejected() { XCTAssertThrowsError(try parse("00:03.000 --> 00:01.000\ntext")) }
    func testUTF16Subtitles() throws { let data = "00:01.000 --> 00:03.000\n字幕".data(using: .utf16)!; XCTAssertEqual(try SubtitleParser.parse(data, filename: "x.srt").text(at: 2000), "字幕") }
}
final class MusicQueueTests: XCTestCase {
    private func entry(_ number: Int) -> PlaybackEntry {
        let id = ResourceID(sourceID: ResourceID.importedSource, objectID: String(number))
        return .whole(MediaItem(location: ResourceLocation(resource: id, relativePath: "\(number).mp3"), title: String(number), kind: .audio, sourceKind: .imported, size: 0, modified: .distantPast, capabilities: .localReadOnly))
    }
    private func queue() -> MusicQueue { var q = MusicQueue(); q.replace([entry(1), entry(2), entry(3)], start: entry(1).id); return q }
    func testQueueDedupAndEmpty() { var q = MusicQueue(); q.replace([entry(1), entry(1)], start: nil); XCTAssertEqual(q.entries.count, 1); q.clear(); XCTAssertNil(q.current); XCTAssertNil(q.neighbor(direction: 1, automatic: true)) }
    func testQueueNextAndPrevious() { var q = queue(); XCTAssertEqual(q.neighbor(direction: 1, automatic: true)?.id, entry(2).id); q.select(entry(2).id); XCTAssertEqual(q.neighbor(direction: -1, automatic: false)?.id, entry(1).id) }
    func testRepeatOneAndManualNext() { var q = queue(); q.repeatMode = .one; XCTAssertEqual(q.neighbor(direction: 1, automatic: true)?.id, entry(1).id); XCTAssertEqual(q.neighbor(direction: 1, automatic: false)?.id, entry(2).id) }
    func testRepeatAllBoundary() { var q = queue(); q.select(entry(3).id); XCTAssertNil(q.neighbor(direction: 1, automatic: true)); q.repeatMode = .all; XCTAssertEqual(q.neighbor(direction: 1, automatic: true)?.id, entry(1).id) }
    func testShuffleVisitsEveryEntryOnce() { var q = queue(); q.setShuffle(true); XCTAssertEqual(q.ordered.first?.id, entry(1).id); XCTAssertEqual(Set(q.ordered.map(\.id)), Set(q.entries.map(\.id))); q.setShuffle(false); XCTAssertEqual(q.ordered.map(\.id), q.entries.map(\.id)) }
    func testRemoveCurrentAdvances() { var q = queue(); q.remove(entry(1).id); XCTAssertEqual(q.currentID, entry(2).id); q.remove(entry(2).id); q.remove(entry(3).id); XCTAssertNil(q.currentID) }
    func testMovePreservesCurrent() { var q = queue(); q.move(from: IndexSet(integer: 0), to: 3); XCTAssertEqual(q.entries.map(\.id), [entry(2).id, entry(3).id, entry(1).id]); XCTAssertEqual(q.currentID, entry(1).id) }
    func testAppendPreservesCurrent() { var q = queue(); q.select(entry(2).id); q.append([entry(3), entry(4)]); XCTAssertEqual(q.entries.count, 4); XCTAssertEqual(q.currentID, entry(2).id) }
    func testSleepTimerDeadlineAndCancellation() { var t = SleepTimer(); t.start(minutes: 3, now: 100); XCTAssertFalse(t.expired(now: 279)); XCTAssertTrue(t.expired(now: 280)); XCTAssertFalse(t.expired(now: 281)); t.start(minutes: 1, now: 300); t.cancel(); XCTAssertNil(t.deadline) }
    func testResumeCompletionThreshold() { XCTAssertEqual(VideoResumeRules.position(saved: 95, duration: 100, enabled: true, permitted: true), 0); XCTAssertEqual(VideoResumeRules.position(saved: 94, duration: 100, enabled: true, permitted: true), 94) }
    func testResumePrivacyAndDisabled() { XCTAssertEqual(VideoResumeRules.position(saved: 80, duration: 100, enabled: true, permitted: false), 0); XCTAssertEqual(VideoResumeRules.position(saved: 80, duration: 100, enabled: false, permitted: true), 0) }
    func testCueResumeIsTrackRelativeAndHonorsCompletion() {
        var e = entry(1); e.startMilliseconds = 100_000; e.endMilliseconds = 200_000; e.tags.track = 2
        let saved = MediaProgress(chapterID: e.id, playbackMilliseconds: 196_000, durationMilliseconds: 400_000)
        XCTAssertEqual(e.resumePosition(saved: saved, enabled: true, permitted: true, percent: 95), 100_000)
        XCTAssertEqual(e.resumePosition(saved: MediaProgress(chapterID: e.id, playbackMilliseconds: 140_000, durationMilliseconds: 400_000), enabled: true, permitted: true, percent: 95), 140_000)
    }
    func testCueDifferentTrackDoesNotReusePosition() { var e = entry(1); e.startMilliseconds = 100_000; e.tags.track = 2; XCTAssertEqual(e.resumePosition(saved: MediaProgress(chapterID: "other", playbackMilliseconds: 120_000, durationMilliseconds: 400_000), enabled: true, permitted: true, percent: 95), 100_000) }
    func testHiddenAndCategoryPrivacy() { var item = entry(1).item; var p = HistoryPolicy(); XCTAssertTrue(PlaybackPrivacy.permits(item, policy: p)); item.hidden = true; XCTAssertFalse(PlaybackPrivacy.permits(item, policy: p)); item.hidden = false; p.enabledMask &= ~(1 << HistoryCategory.music.rawValue); XCTAssertFalse(PlaybackPrivacy.permits(item, policy: p)) }
    func testServerRequiresMediaPrivacySwitch() { var item = entry(1).item; item.sourceKind = .plex; var p = HistoryPolicy(); p.enabledMask &= ~(1 << HistoryCategory.music.rawValue); XCTAssertFalse(PlaybackPrivacy.permits(item, policy: p)) }
    func testQueueCodableRoundTrip() throws { var q = queue(); q.setShuffle(true); let decoded = try JSONDecoder().decode(MusicQueue.self, from: JSONEncoder().encode(q)); XCTAssertEqual(q, decoded) }
    func testPersistedQueueRejectsNegativeOrOverflowTimeline() { var q = MusicQueue(); var e = entry(1); e.startMilliseconds = -1; q.replace([e], start: e.id); XCTAssertThrowsError(try q.validated()); e.startMilliseconds = Int64.max; q.replace([e], start: e.id); XCTAssertThrowsError(try q.validated()) }
    func testExtremePlaybackProgressClamped() throws { var state = CatalogSnapshot(); state.progress = [CatalogProgress(id: entry(1).item.id, progress: MediaProgress(playbackMilliseconds: Int64.min, durationMilliseconds: Int64.max))]; let p = try state.validated().progress[0].progress; XCTAssertEqual(p.playbackMilliseconds, 0); XCTAssertEqual(p.durationMilliseconds, MusicQueue.maximumMilliseconds) }
}
