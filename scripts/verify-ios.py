#!/usr/bin/env python3
"""Offline structural checks, not a substitute for Swift type checking or xcodebuild.

Cloud execution uses stdlib only. A strict parser covers the YAML subset used here;
if PyYAML is installed, its independent parser is also run (BaseLoader preserves 'on').
"""
import hashlib
import base64
import binascii
import json
import os
from pathlib import Path
import plistlib
import re
import struct
import sys
import zipfile
import io
import zlib
import bisect

ROOT = Path(__file__).resolve().parents[1]
CHECKS = 0


def require(condition, message):
    global CHECKS
    CHECKS += 1
    if not condition:
        raise ValueError(message)


def text(name):
    return (ROOT / name).read_text(encoding='utf-8')


def yaml_subset(source):
    """Parse only indentation maps/lists, scalar values, flow lists and | blocks.

    Reject unsupported syntax rather than accepting it as valid YAML. Build files
    intentionally stay in this small subset so a clean runner needs no pip install.
    """
    rows = []
    for number, raw in enumerate(source.splitlines(), 1):
        if not raw.strip() or raw.lstrip().startswith('#'):
            continue
        if '\t' in raw:
            raise ValueError(f'YAML tab at {number}')
        indent = len(raw) - len(raw.lstrip())
        rows.append((indent, raw.strip(), number, raw))

    def scalar(value):
        if value.startswith('"'):
            return json.loads(value)
        if value.startswith("'"):
            require(value.endswith("'"), 'YAML unterminated single quote')
            return value[1:-1].replace("''", "'")
        if value.startswith('['):
            require(value.endswith(']'), 'YAML invalid flow sequence')
            return [scalar(x.strip()) for x in value[1:-1].split(',') if x.strip()]
        require(not value.startswith(('{', '&', '*', '!', '>', '- ')), 'YAML unsupported scalar')
        require(': ' not in value, 'YAML unquoted colon')
        return value

    def field(value):
        match = re.fullmatch(r'([A-Za-z_][A-Za-z0-9_.-]*):(?:\s+(.*))?', value)
        require(match is not None, 'YAML invalid mapping: ' + value)
        return match.group(1), match.group(2) or ''

    def value_after(i, parent, value):
        if value == '|':
            end = i + 1
            while end < len(rows) and rows[end][0] > parent:
                end += 1
            require(end > i + 1, 'YAML empty script block')
            return '\n'.join(row[3] for row in rows[i+1:end]), end
        if value:
            return scalar(value), i + 1
        if i + 1 < len(rows) and rows[i + 1][0] > parent:
            return node(i + 1, rows[i + 1][0])
        return None, i + 1

    def mapping(i, indent, initial=None):
        result = {} if initial is None else initial
        while i < len(rows) and rows[i][0] == indent and not rows[i][1].startswith('- '):
            key, value = field(rows[i][1])
            require(key not in result, 'YAML duplicate key ' + key)
            result[key], i = value_after(i, indent, value)
        return result, i

    def node(i, indent):
        if not rows[i][1].startswith('- '):
            return mapping(i, indent)
        result = []
        while i < len(rows) and rows[i][0] == indent and rows[i][1].startswith('- '):
            rest = rows[i][1][2:]
            if re.match(r'^[A-Za-z_][A-Za-z0-9_.-]*:', rest):
                key, value = field(rest)
                first, i = value_after(i, indent + 2, value)
                item, i = mapping(i, indent + 2, {key: first})
            else:
                item, i = scalar(rest), i + 1
            result.append(item)
        return result, i

    require(bool(rows), 'Empty YAML')
    result, consumed = node(0, 0)
    require(consumed == len(rows), 'YAML unexpected indentation or unparsed input')
    return result


def strings(name):
    source = text(name)
    pattern = re.compile(r'\s*("(?:[^"\\]|\\.)*")\s*=\s*("(?:[^"\\]|\\.)*")\s*;', re.S)
    values = {}
    pos = 0
    for match in pattern.finditer(source):
        require(not source[pos:match.start()].strip(), name + ': invalid syntax')
        key, value = json.loads(match[1]), json.loads(match[2])
        require(key not in values, name + ': duplicate ' + key)
        values[key] = value
        pos = match.end()
    require(not source[pos:].strip(), name + ': trailing syntax')
    return values


def stripped_swift(source):
    # Preserve line counts while removing comments and ordinary/raw string contents.
    result = []
    i = 0
    while i < len(source):
        if source.startswith('//', i):
            end = source.find('\n', i)
            i = len(source) if end < 0 else end
            continue
        if source.startswith('/*', i):
            depth = 1; i += 2
            while i < len(source) and depth:
                if source.startswith('/*', i): depth += 1; i += 2
                elif source.startswith('*/', i): depth -= 1; i += 2
                else:
                    if source[i] == '\n': result.append('\n')
                    i += 1
            require(depth == 0, 'Unclosed Swift comment')
            continue
        match = re.match(r'(#{0,8})("""|")', source[i:])
        if match:
            hashes, quote = match.groups(); i += len(match[0]); ending = quote + hashes
            while i < len(source):
                if source.startswith('\\' + hashes, i):
                    i += 2 + len(hashes); continue
                if source.startswith(ending, i):
                    i += len(ending); break
                if source[i] == '\n': result.append('\n')
                i += 1
            else: raise ValueError('Unclosed Swift string')
            result.append('0')
            continue
        result.append(source[i]); i += 1
    return ''.join(result)


def check_swift(path):
    source = path.read_text(encoding='utf-8')
    clean = stripped_swift(source)
    stack = []
    for c in clean:
        if c in '([{': stack.append(c)
        elif c in ')]}':
            require(stack and stack.pop() == {')': '(', ']': '[', '}': '{'}[c], f'{path.name}: bracket mismatch')
    require(not stack, f'{path.name}: unclosed brackets')
    forbidden = [r'@Observable\b', r'#Preview\b', r'\.symbolEffect\b', r'\bimport SwiftData\b', r'\bContentUnavailableView\b', r'\bcontainerRelativeFrame\s*\(', r'\bscrollPosition\s*\(', r'\bsensoryFeedback\s*\(', r'\bMeshGradient\b', r'\bphaseAnimator\s*\(', r'\.onChange\([^\n]*\)\s*\{\s*\w+\s*,\s*\w+\s+in']
    for pattern in forbidden:
        require(not re.search(pattern, clean), f'{path.name}: post-iOS16 API {pattern}')
    network_directories = [ROOT / 'App' / name for name in ['Network', 'Sources', 'Transfers']]
    network_allowed = any(folder in path.parents for folder in network_directories)
    require(network_allowed or ('URLSession' not in clean and 'NWConnection' not in clean and 'NWBrowser' not in clean), path.name + ': network outside dedicated adapters')
    require('WKWebView' not in clean, path.name + ': embedded web runtime')
    if (ROOT / 'Core') in path.parents:
        require(not re.search(r'import\s+(UIKit|SwiftUI|PDFKit|ImageIO|CoreText|Combine)\b', clean), path.name + ': UI framework in core')
    if re.search(r'class\s+\w+\s*:\s*(?:UIKit\.)?UIGestureRecognizer\b', clean):
        require(re.search(r'^import UIKit\.UIGestureRecognizerSubclass\s*$', clean, re.M), path.name + ': missing recognizer subclass module')
    return source, clean


def swift_body(source, signature):
    clean = stripped_swift(source)
    start = clean.index(signature)
    start = clean.index('{', start)
    depth = 1
    end = start + 1
    while depth:
        if clean[end] == '{': depth += 1
        elif clean[end] == '}': depth -= 1
        end += 1
    return clean[start+1:end-1]


def audit_regressions():
    decoder = text('Core/TextDecoder.swift')
    for marker in ['dominant > minority', 'dominant >= minority * 2', 'pairs / 32', '(pairs + 2) / 3', 'utf8 == nil', 'score(text) > -1']:
        require(marker in decoder, 'UTF-16 heuristic source guard: ' + marker)

    def quality(value):
        score = 0
        for char in value:
            code = ord(char)
            if 0x4e00 <= code <= 0x9fff: score += 1
            elif 0x3000 <= code <= 0x303f or 0xff00 <= code <= 0xffef: score += 1.2
            elif 0xe000 <= code <= 0xf8ff or code == 0xfffd: score -= 10
            elif code <= 8 or 14 <= code <= 31 or 127 <= code <= 159: score -= 20
        return score / max(1, len(value))

    def detect(data):
        try: utf8 = data.decode('utf-8')
        except UnicodeDecodeError: utf8 = None
        sample = data[:65536]
        if len(sample) >= 4 and len(data) % 2 == 0:
            pairs = len(sample) // 2
            even = sample[0:pairs*2:2].count(0)
            odd = sample[1:pairs*2:2].count(0)
            dominant, minority = max(even, odd), min(even, odd)
            minimum = max(1, pairs // 32) if utf8 is None else max(1, (pairs + 2) // 3)
            if dominant >= minimum and dominant > minority and dominant >= minority * 2:
                encoding = 'utf-16-le' if odd > even else 'utf-16-be'
                try: value = data.decode(encoding)
                except UnicodeDecodeError: pass
                else:
                    if quality(value) > -1: return value, encoding
        return utf8, 'utf-8' if utf8 is not None else None

    for value in ['第一章 中文測試\n正文。', 'ASCII text\nline two', '第一章 😀\n正文。 EOF']:
        for encoding in ['utf-16-le', 'utf-16-be']:
            require(detect(value.encode(encoding)) == (value, encoding), 'No-BOM UTF-16 sample ' + encoding)
    for value in ['hello\0world!', '\0hello world', 'A\0B!CDEF', '中文\0正文', 'plain UTF-8', '\0\0\0\0']:
        require(detect(value.encode('utf-8')) == (value, 'utf-8'), 'Sparse/control NUL UTF-8 regression')
    require(detect(b'\0\x01\0\x02')[1] != 'utf-16-be', 'Binary control bytes are not UTF-16 text')
    tests = text('Tests/ReaderCoreTests/DocumentTests.swift')
    require('TextDecoder.decode(text.data(using: .utf16LittleEndian)!).text, text' in tests, 'Original failing UTF-16LE test retained')
    for name in ['testNoBOMUTF16BothByteOrders', 'testSparseNULUTF8IsNotUTF16', 'testTextNavigationUnicodeBoundariesAndBinarySearch', 'testTextParsingCancellationAndLargeLines']:
        require('func ' + name in tests, 'Missing document regression ' + name)

    session = text('App/Reader/ReaderSession.swift')
    select = swift_body(session, 'func selectLayout(')
    reload = swift_body(session, 'func reload(')
    require('guard ready, layout != mode else' in select and 'loadGeneration' not in select, 'Layout cannot invalidate an in-flight document load')
    require('token == self.loadGeneration' in reload and 'loadGeneration += 1' in reload, 'Independent document load token')
    require(session.count('let operation = operation, !operation.isCancelled') == 2, 'Load/render callbacks retain their operation until main-thread delivery')
    require('self.charset = attemptedCharset' in reload and 'self.requestedCharset = self.charset' in reload, 'Commit charset only after successful load and roll back requested charset')
    persist = swift_body(session, 'func persist(')
    require('successfulSnapshot' in persist and 'charset: snapshot.charset' in persist, 'Persistence uses last successful charset/progress snapshot')
    screen = text('App/Reader/ReaderScreen.swift')
    require('session.reload(charset: .automatic)' in screen and '.disabled(!session.ready)' in screen, 'Encoding recovery action and loading layout menu guard')
    require('session.charset = value' not in screen, 'Picker must not persist attempted encoding')
    prepare = swift_body(session, 'func prepareTextScroll(')
    require('!continuous || horizontal' in prepare and 'layout = .continuousVertical' in prepare and 'invalidateCanvas()' in prepare, 'TXT by-line forces vertical and invalidates restoration readiness')
    driver = text('App/Reader/AutoTurnDriver.swift')
    require('ready: session.ready && session.canvasReady' in driver, 'Autoplay waits for anchor restoration')
    require('link.invalidate(); return' in driver and 'session.currentRenderFailed' in driver, 'DisplayLink lifecycle and failed-page stop')

    gestures = text('App/Reader/ReaderGestures.swift')
    require('Timer.scheduledTimer' not in gestures and 'RunLoop.main.add(next, forMode: .common)' in gestures and '#selector(holdTimerFired(_:))' in gestures, 'Hold timer uses common modes and selector')
    require('case .possible: state = .failed' in gestures and 'case .began, .changed: state = .cancelled' in gestures, 'Legal recognizer cancellation transitions')
    require('interactionActive = false; onCancel?(false)' in gestures, 'Competition reset notifies cancellation exactly once')
    require('private let edge = ContentsEdgeRecognizer()' in gestures and 'func gestureRecognizerShouldBegin' not in gestures, 'Edge threshold remains possible until decisive movement')
    require('pan.require(toFail: edge)' in gestures and 'controller.scrollRecognizer.require(toFail: edge)' in gestures, 'Both inner and outer pan defer to contents edge')
    for marker in ['ReaderRules.edgeWidth', 'ReaderRules.edgeHeight', 'ReaderRules.touchSlop', 'session.zoomTargetAction?(point)']:
        require(marker in gestures, 'Shared gesture/target guard ' + marker)

    canvas = text('App/Reader/ReaderCanvas.swift')
    require('view.isMultipleTouchEnabled = true' in canvas, 'Canvas observes second fingers')
    require('collection.indexPathForItem(at: local)' in canvas and 'private weak var zoomCell' in canvas and 'cell.binding == zoomBinding' in canvas, 'Touch-hit zoom target with reuse identity')
    require('gestures?.coordinate(cell.zoom.panGestureRecognizer)' in canvas, 'Every reused zoom pan receives edge dependency')
    jump = swift_body(canvas, 'func jump(')
    require('session.continuous ? ReaderRules.clamp(fraction, 0, 1) : 0' in jump, 'Paged jump resets fractional progress')
    require('CGFloat(fraction)' not in jump and 'fraction: restoredFraction' in jump, 'All jump coordinates and persisted fractions are normalized')
    require('if jump(session.page' in canvas and 'session.restoredCanvas(generation:' in canvas, 'Restoration readiness follows a successful anchor jump')
    require('driver.stop(); session.restoringCanvas()' in swift_body(canvas, 'func detach('), 'Detach stops playback and restores idle timer')
    require('Result<UIImage, Error>' in session and 'try? source.render' not in session, 'Render errors are explicit Results')
    require('case .failure:' in canvas and 'failures[position].isHidden = false' in canvas and 'self.collection.reloadItems(at: [index])' in canvas, 'Render failure placeholder and bound-cell retry')
    for locale in ['en', 'zh-Hans']:
        require({'error_render', 'charset_auto_retry'} <= strings('Resources/' + locale + '.lproj/Localizable.strings').keys(), 'Localized recovery actions ' + locale)

    paginator = text('App/Reader/TextPaginator.swift')
    navigation = text('Core/TextNavigation.swift')
    source = text('App/Reader/TextPageSource.swift')
    require('TextNavigation.pageLength(' in paginator and 'rangeOfComposedCharacterSequence' in navigation, 'Composed-cluster fallback')
    require('guard visible.length > 0 else' in paginator and 'throw DocumentError.unavailable' in paginator, 'Impossible CoreText layout fails explicitly instead of blank pages')
    require('let formFeeds = try TextNavigation.formFeeds' in paginator and 'var separator = 0' in paginator and 'ns.range(of:' not in paginator, 'Form-feed scan is outside pagination loop')
    require('attributedSubstring' not in paginator and 'private let framesetter: CTFramesetter' in source, 'One shared CoreText document instead of all attributed page copies')
    require('TextNavigation.page(for:' in source and 'pages.lastIndex(where:' not in source, 'Binary chapter/page mapping')
    require('components(separatedBy:' not in text('Core/ChapterParser.swift'), 'Chapter parser streams bounded line ranges')
    for name in ['Core/ChapterParser.swift', 'Core/TextNavigation.swift', 'App/Reader/TextPaginator.swift', 'App/Reader/TextPageSource.swift']:
        require('if isCancelled() { throw CancellationError() }' in text(name), 'Cancellable text work ' + name)
    # Independent search reference checks duplicate offsets and all boundaries.
    for starts in [[], [0], [0, 4, 4, 10], list(range(0, 500000, 10))]:
        for offset in [-1, 0, 4, 5, 10, 499999, 10**12]:
            low, high = 0, len(starts)
            while low < high:
                mid = low + (high-low)//2
                if starts[mid] <= offset: low = mid + 1
                else: high = mid
            require(max(0, low-1) == max(0, bisect.bisect_right(starts, offset)-1), 'UTF-16 offset binary-search model')

    zip_source = text('Core/ZIPReader.swift')
    pointer = zip_source.split('stream.src_ptr = input; stream.src_size = count', 1)[1]
    require(re.match(r'\s*defer\s*\{\s*stream.src_ptr = UnsafePointer\(output\)\s*stream.src_size = 0\s*\}', pointer), 'Input pointer resets before withUnsafeBytes exits, including errors')
    require('if readCount < entry.compressedSize { break }' in pointer and 'if stream.dst_size > 0 { throw DocumentError.corrupt }' in pointer, 'Intermediate input exhaustion refills; final partial output must END')
    require('produced > 0 || stream.src_size < before' in pointer and 'guard stream.src_size == 0, readCount == entry.compressedSize' in pointer, 'Deflate no-progress and exact END checks retained')
    require('validateDescriptor(ordered[i]' in zip_source and 'bound: bound' in zip_source, 'Descriptor fields constrained to next local record boundary')
    archive_tests = text('Tests/ReaderCoreTests/ArchiveTests.swift')
    for encoded in re.findall(r'\(\d[\d_]*, "([A-Za-z0-9+/=]+)"\)', archive_tests):
        payload = base64.b64decode(encoded, validate=True)
        decoded = zlib.decompress(payload, -15)
        require(len(decoded) in [65536, 131072] and decoded == b'x' * len(decoded), 'Independent final full-output Deflate fixture')
    for count in [0, 65535, 65536, 131072, 196613]:
        plain = bytes(((i * 31) ^ (i >> 8)) & 255 for i in range(count))
        payload, offset = bytearray(), 0
        while True:
            n = min(65535, count - offset)
            payload.extend(struct.pack('<BHH', int(offset + n == count), n, n ^ 65535))
            payload.extend(plain[offset:offset+n]); offset += n
            if offset == count: break
        require(zlib.decompress(payload, -15) == plain, 'RFC1951 multichunk boundary fixture ' + str(count))
        stream = zlib.decompressobj(-15)
        output = b''.join(stream.decompress(payload[i:i+65536]) for i in range(0, len(payload), 65536))
        require(stream.eof and output == plain, 'Independent chunked Deflate reference ' + str(count))

    journal = text('Core/LibraryJournal.swift')
    store = text('App/Library/LibraryStore.swift')
    index = text('Core/LibraryModels.swift')
    require('ids.insert(value.id).inserted' in index and 'book.progress.realPage = min(max(0,' in index, 'Duplicate IDs and overflow-safe progress normalization')
    recover = swift_body(journal, 'func recoverPending(')
    require(recover.index('let operation = try validated(') < recover.index('try apply(') < recover.index('try writeIndex(') < recover.index('try FileManager.default.removeItem('), 'Validate journal before mutation; clear only after durable indexes')
    saving = swift_body(journal, 'func saveProgress(')
    require(saving.index('recoverPending(root: root)') < saving.index('next.firstIndex') < saving.index('try writeIndex('), 'Recover pending transaction before deriving progress snapshot')
    actor_save = swift_body(store, 'func saveProgress(')
    require(actor_save.index('try recoverPending()') < actor_save.index('LibraryJournal.saveProgress('), 'Actor commits recovered memory before any later progress failure')
    require('LibraryIndex.validated(' in store and 'Dictionary(uniqueKeysWithValues:' not in store, 'Validate startup index before recovery/index dictionary')
    require('testFailedRecoveryBlocksProgressAndRetainsJournal' in text('Tests/ReaderCoreTests/LibraryIndexTests.swift'), 'Filesystem fault-injection regression registered')
    print('PASS second-audit P0/P1 source gates and independent UTF-16 / offset / Deflate fixture models (not Swift execution)')


def audit_milestone_one(settings, en, zh):
    groups = {
        'Core': 'MediaModels BrowserRules CatalogSnapshot ComicSeries EPUBParser EbookMarkup ProbeLatch SafeXML TARReader ThemeRules TextAppearance PaletteCatalog',
        'App/Shell': 'AppShell AppRouter', 'App/Theme': 'ThemeStore',
        'App/Browse': 'BrowseHome FilesAccess FileActions ArchiveBrowser',
        'App/History': 'HistoryView', 'App/Library': 'MediaGrid LibraryHome',
        'App/Reader': 'EPUBPageSource ReaderHUD ReaderMetadata', 'App/Settings': 'LocalSettings',
        'Tests/ReaderCoreTests': 'MilestoneModelTests EPUBTests DiagnosticsConcurrencyTests TARTests'
    }
    for folder, names in groups.items():
        for name in names.split(): require((ROOT / folder / (name + '.swift')).is_file(), 'M1 file ' + name)
    project = text('project.yml')
    require('AMSMB2' in project and 'MobileVLCKit.framework' in project, 'M3 preserves SMB and adds the audited official VLC app dependency')
    report = text('Core/DiagnosticReport.swift')
    require('let appVersion = "' + settings['MARKETING_VERSION'] + '"' in report and 'let build = ' + settings['CURRENT_PROJECT_VERSION'] in report, 'Diagnostic version matches project')
    build = text('scripts/build-unsigned-ipa.sh')
    require('test "$version" = ' + settings['MARKETING_VERSION'] in build and 'test "$build" = ' + settings['CURRENT_PROJECT_VERSION'] in build, 'IPA version matches project')
    app_yml = text('project.yml')
    require('SWIFT_TREAT_WARNINGS_AS_ERRORS: YES' in app_yml and 'GCC_TREAT_WARNINGS_AS_ERRORS: YES' in app_yml, 'App target treats warnings as errors')
    require('SWIFT_TREAT_WARNINGS_AS_ERRORS=YES' not in build, 'Avoid forcing Werror onto third-party SwiftPM targets')
    shell = text('App/Shell/AppShell.swift')
    for token in ['NavigationStack', 'LVNavigationRail', 'LVNavigationBar', 'libraryPath', 'browsePath', 'historyPath', 'settingsPath', 'fullScreenCover']:
        require(token in shell, 'M1 navigation ' + token)
    require('case library, browse, history, settings' in text('App/Shell/AppRouter.swift'), 'Exact four-tab order')
    require(en['library'] == 'Library' and zh['library'] == '图库' and zh['browse'] == '浏览' and zh['history'] == '历史', 'Exact navigation labels')
    latch = text('Core/ProbeLatch.swift')
    require('class ProbeLatch: @unchecked Sendable' in latch, 'Locked latch explicitly Sendable')
    body = swift_body(latch, 'func finish(')
    require(body.index('lock.lock()') < body.index('continuation = nil') < body.index('lock.unlock()') < body.index('resume(returning:'), 'Latch clears once and resumes outside lock')
    files = text('App/Browse/FilesAccess.swift')
    for token in ['bookmarkData', 'bookmarkDataIsStale', 'startAccessingSecurityScopedResource', 'stopAccessingSecurityScopedResource', 'isSymbolicLinkKey', 'Task.checkCancellation']:
        require(token in files, 'Bookmark/scanning boundary ' + token)
    rules = text('Core/BrowserRules.swift')
    require('var defaultMask = 504' in rules and 'sourceKind == .imported' in rules, 'History mask and destructive ownership guard')
    require('media-index-v1.json' in text('Core/MediaIndex.swift') and 'next.validated()' in text('Core/MediaIndex.swift'), 'Versioned validated atomic catalog')
    for value in ['0x2F3E46', '0x354F52', '0x52796F', '0x84A98C', '0xCAD2C5', '0x1B232A', '0x2D4A53', '0x86B3C4', '0xD0E4EE', '0xF7FBFF']:
        require(value in text('Core/PaletteCatalog.swift'), 'Exact Android shade ' + value)
    require(re.findall(r'Palette\(id: (\d+),', text('Core/PaletteCatalog.swift')) == [str(i) for i in range(1, 70)], 'All 69 original palette IDs')
    for i in range(1, 70): require('palette_' + str(i) in en and 'palette_' + str(i) in zh, 'Translated palette ' + str(i))
    for token in ['META-INF/container.xml', 'manifest', 'spine', 'navpoint', 'encryption.xml', 'maxTotalText']:
        require(token in text('Core/EPUBParser.swift'), 'EPUB parse/safety ' + token)
    require('externalEntityResolvingPolicy = .never' in text('Core/SafeXML.swift'), 'Shared XML refuses external entities')
    # Check literal UI keys, then enumerate dynamically generated key families.
    pattern = r'\b(?:Text|Button|Label|Menu|Section|Picker|Toggle|NavigationLink|DisclosureGroup|LabeledContent|SecureField|TextField|NSLocalizedString)\(\s*"([A-Za-z][a-z0-9_-]*)"'
    for path in (ROOT / 'App').rglob('*.swift'):
        for key in re.findall(pattern, path.read_text(encoding='utf-8')):
            require(key in en and key in zh, str(path.relative_to(ROOT)) + ': untranslated UI key ' + key)
    for prefix, values in [('media_', 'directory gallery image archive pdf text epub ebook video audio playlist disc file'.split()), ('history_category_', range(9)), ('browse_mode_', range(7)), ('theme_', [-1, 0, 1]), ('source_', ['available', 'stale', 'revoked', 'offline']), ('sort_', ['name', 'date', 'size']), ('ratio_', ['portrait', 'galleryPortrait', 'square', 'natural']), ('subtitle_', ['info', 'filename', 'author', 'series'])]:
        for value in values: require(prefix + str(value) in en, 'Dynamic UI key ' + prefix + str(value))
    require('testTimeoutAndCompletionRaceResumesExactlyOnce' in text('Tests/ReaderCoreTests/DiagnosticsConcurrencyTests.swift'), 'Latch race regression')
    info = plistlib.loads((ROOT / 'Config/Info.plist').read_bytes())
    require({'org.idpf.epub-container', 'public.audio', 'public.movie', 'public.tar-archive', 'moe.tarsin.localviewer.cbt'} <= set(info['CFBundleDocumentTypes'][0]['LSItemContentTypes']), 'M1 actual document types registered')
    require('Apple libcompression (arm64 macOS 15 / Xcode 16.4)' in text('Tests/ReaderCoreTests/ArchiveTests.swift'), 'Apple Compression compatibility assertion preserved')
    print('PASS M1 navigation / themes / EPUB / bookmarks / capabilities / history / localization / migration / latch gates')


def audit_milestone_two(project, en, zh):
    require(project['packages'] == {'AMSMB2': {'url': 'https://github.com/amosavian/AMSMB2.git', 'revision': '1726aaaf7adf63d7d1d2a0c5d1b0e635028215c0'}}, 'Exact AMSMB2 4.0.3 source pin')
    dependencies = project['targets']['LocalViewerReader']['dependencies']
    require([value for value in dependencies if 'package' in value] == [{'package': 'AMSMB2', 'product': 'AMSMB2', 'embed': 'true'}], 'App embeds dynamic SMB product')
    require({'Security.framework', 'Network.framework'} <= {value['sdk'] for value in dependencies if 'sdk' in value}, 'Native security / discovery frameworks')
    pins = json.loads(text('Config/Package.resolved'))['pins']
    require({pin['identity']: pin['state']['revision'] for pin in pins} == {'amsmb2': '1726aaaf7adf63d7d1d2a0c5d1b0e635028215c0', 'swift-atomics': 'cd142fd2f64be2100422d658e7411e39489da985'}, 'All direct/transitive package pins')
    credentials = text('App/Sources/CredentialStore.swift')
    for marker in ['kSecClassGenericPassword', 'kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly', 'id.uuidString + ":" + field.rawValue', 'SecItemCopyMatching', 'SecItemUpdate', 'SecItemDelete']:
        require(marker in credentials, 'Keychain boundary ' + marker)
    require('struct SourceCredentials: Codable' not in credentials, 'Credential values cannot be JSON encoded')
    config = text('Core/NetworkPolicy.swift').split('struct NetworkSource', 1)[1].split('struct AlternateApproval', 1)[0]
    require(not re.search(r'var\s+(password|token|username)\b', config), 'Persisted source has no credential fields')
    transport = text('App/Network/HTTPTransport.swift')
    for marker in ['URLSessionConfiguration.ephemeral', 'httpCookieStorage = nil', 'urlCredentialStorage = nil', 'urlCache = nil', 'NSURLAuthenticationMethodHTTPDigest', 'NSURLAuthenticationMethodHTTPBasic', 'authenticationScope', 'cancelAuthenticationChallenge', 'NetworkPolicy.redirect', 'session.bytes', 'session.upload', 'Task.checkCancellation']:
        require(marker in transport, 'HTTP boundary ' + marker)
    require('performDefaultHandling' in transport and 'serverTrust' not in transport, 'System TLS trust only')
    policy = text('Core/NetworkPolicy.swift')
    for marker in ['hops < 8', 'sourceID == source.id', 'accountReference == source.accountReference', 'revision == source.revision', 'serverID == observedID', 'secretQuery', 'insecureTransport', 'catalogReadOnly']:
        require(marker in policy, 'Route / approval / write policy ' + marker)
    smb = text('App/Network/SMBProvider.swift')
    for marker in ['import AMSMB2', 'actor SMBProvider', 'connectShare(name: share, encrypted:', 'listShares()', 'contentsOfDirectory(atPath:', 'attributesOfItem(atPath:', 'client.contents(atPath:', 'client.uploadItem(at:', 'client.disconnectShare()', 'withTaskCancellationHandler', 'isSymbolicLinkKey']:
        require(marker in smb, 'Real SMB adapter ' + marker)
    require('JSONEncoder' not in smb and '.encode(' not in smb, 'SMB manager never serialized')
    queue = text('App/Transfers/TransferCenter.swift')
    for marker in ['TransferRules.applying', 'TransferRules.mayStart', 'tasks[id]?.cancel()', 'await task.value', 'provider.read', 'provider.upload', 'store.importDocument', 'workspace.register', 'stat.validator', 'source.revision']:
        require(marker in queue, 'Queue integration ' + marker)
    require('SecureTransferRecord' in queue and 'field: .transferQueue' in queue, 'Credential-bearing queue descriptors persist only in Keychain')
    require('LibraryJournal.write' not in text('App/Transfers/SecureTransferJournal.swift'), 'No credential-bearing transfer descriptor on disk')
    for probe in ['network_policy', 'network_parsers', 'transfer_rules', 'smb_runtime']:
        require('probe_' + probe in en and 'probe_' + probe in zh, 'Localized offline network probe ' + probe)
    build = text('scripts/build-unsigned-ipa.sh')
    for marker in ['-resolvePackageDependencies', '-onlyUsePackageVersionsFromResolvedFile', 'verify-smb-package.py', 'audit-embedded-frameworks.py', 'Frameworks/AMSMB2.framework', 'otool -L', '-warnings-as-errors']:
        require(marker in build, 'Pinned-source and embedded-dylib build guard ' + marker)
    for name in ['NetworkPolicyTests', 'NetworkParserTests', 'TransferAndRangeTests']:
        require((ROOT / 'Tests/ReaderCoreTests' / (name + '.swift')).is_file(), 'M2 XCTest group ' + name)
    for failure in 'invalidAddress insecureTransport authentication permission readOnly identityMismatch approvalRequired offline tls notFound conflict rangeUnsupported changed malformed tooLarge cancelled server'.split():
        require('network_error_' + failure in en and 'network_error_' + failure in zh, 'Redacted error localization ' + failure)
    for kind in 'webDAV smb opds plex emby jellyfin navidrome'.split():
        require('network_kind_' + kind in en and 'network_kind_' + kind in zh, 'Protocol localization ' + kind)
    for state in 'queued running paused failed completed cancelled'.split():
        require('transfer_state_' + state in en and 'transfer_state_' + state in zh, 'Queue localization ' + state)
    print('PASS M2 Keychain / route policy / real network adapters / queue / pinned SwiftPM / framework audit gates')


def audit_milestone_three(project, info, en, zh):
    vendor = json.loads(text('Config/PlaybackVendor.json'))
    require(vendor['version'] == '3.7.5' and vendor['url'] == 'https://download.videolan.org/pub/cocoapods/prod/MobileVLCKit-3.7.5-a213fd11-6de05adc.tar.xz', 'Official VLC version and URL')
    require(vendor['sha256'] == 'a76f7a6cfcde4209b56f943e6e18400659d8a7a93ff482f8b1d059468d11e6be', 'Full VLC archive hash pin')
    require(vendor['arm64_sha256'] == 'c489beab7c4dbe510bdf009dfcbdbdd6c7bf84627a1e2960e6970bc0ac777a42', 'Actual thin VLC arm64 hash pin')
    dependencies = project['targets']['LocalViewerReader']['dependencies']
    require([value for value in dependencies if 'framework' in value] == [{'framework': 'build/Vendor/MobileVLCKit.framework', 'embed': 'true', 'codeSign': 'false'}], 'Real official VLC dylib embedding')
    require({'AVFoundation.framework', 'AVKit.framework', 'MediaPlayer.framework'} <= {value['sdk'] for value in dependencies if 'sdk' in value}, 'Native playback frameworks linked')
    require(info['UIBackgroundModes'] == ['audio'], 'Background audio declaration')
    require('SWIFT_TREAT_WARNINGS_AS_ERRORS' not in project['settings']['base'] and 'GCC_TREAT_WARNINGS_AS_ERRORS' not in project['settings']['base'], 'Werror remains app-target-only')
    build = text('scripts/build-unsigned-ipa.sh')
    require(build.index('python3 scripts/prepare-vlc.py') < build.index('bash scripts/install-xcodegen.sh'), 'Verified VLC framework exists before XcodeGen')
    listed = build.split('xcodebuild -list', 1)[1].split('channel=', 1)[0]
    for marker in ['-clonedSourcePackagesDirPath "$packages"', '-onlyUsePackageVersionsFromResolvedFile', '-disableAutomaticPackageResolution']:
        require(marker in listed, 'Pinned xcodebuild -list guard ' + marker)
    for marker in ['Frameworks/MobileVLCKit.framework/MobileVLCKit', 'prepare-vlc.py', 'audit-embedded-frameworks.py']:
        require(marker in build, 'VLC IPA artifact guard ' + marker)
    require('arm64_sha256' in text('scripts/audit-embedded-frameworks.py') and 'LC_VERSION_MIN_IPHONEOS' in text('scripts/audit-embedded-frameworks.py'), 'Embedded arm64 hash and legacy load-command platform checks')
    retry = text('Core/PlaybackRetry.swift')
    for marker in ['now + 180', 'now + 3', 'now >= deadline', 'httpStatus == nil', 'playing', 'playIntent', 'reset()']:
        require(marker in retry, 'Bounded monotonic playback retry ' + marker)
    native = text('App/Playback/AVPlayerEngine.swift')
    for marker in ['AVQueuePlayer()', 'AVPlayerLayer', 'loadMediaSelectionGroup', 'loadChapterMetadataGroups', 'videoComposition(withPropertiesOf:', 'timeControlStatus == .playing']:
        require(marker in native, 'Real AVPlayer feature ' + marker)
    vlc = text('App/Playback/VLCKitEngine.swift')
    for marker in ['import MobileVLCKit', 'VLCMediaPlayer(options:', '--avcodec-hw=none', 'VLCMedia(url:', 'player.play()', 'addPlaybackSlave', 'currentAudioTrackIndex', 'currentVideoSubTitleIndex']:
        require(marker in vlc, 'Real software decoding ' + marker)
    bridge = text('App/Network/PlaybackHTTPBridge.swift')
    for marker in ['requiredLocalEndpoint', '.ipv4(.loopback)', 'UUID().uuidString', '512 * 1024', 'rewriteHLS', 'NetworkPolicy.sameOrigin', 'PlaybackHTTPRules.range', 'BridgeClientDisconnected', 'withTaskCancellationHandler']:
        require(marker in bridge, 'Session-only streaming bridge ' + marker)
    loader = text('App/Playback/PlaybackResourceLoader.swift')
    for marker in ['AVAssetResourceLoaderDelegate', 'requestedOffset', 'requestsAllDataToEndOfResource', 'request.isCancelled', 'provider.read', 'tasks.removeValue']:
        require(marker in loader, 'Native bounded resource-loader contract ' + marker)
    now = text('App/Playback/NowPlayingService.swift')
    for marker in ['MPNowPlayingInfoCenter', 'MPRemoteCommandCenter', 'nextTrackCommand', 'previousTrackCommand', 'changePlaybackPositionCommand', 'MPMediaItemArtwork']:
        require(marker in now, 'Real lock-screen integration ' + marker)
    require('PlaybackPrivacy.permits(current, policy: state.historyPolicy)' in text('Core/MediaIndex.swift'), 'History/privacy rechecked at durable playback commit')
    shell = text('App/Shell/AppShell.swift')
    require('MusicMiniPlayer(coordinator: playback, session: playback.music, reader: true)' in shell, 'Reader coexistence uses same music session')
    coordinator = text('App/Playback/PlaybackCoordinator.swift')
    require('isIdleTimerDisabled = false' not in coordinator and 'previousIdleTimer' in text('App/Video/VideoPlayerController.swift'), 'Music cannot override reader keep-awake; video restores its own snapshot')
    require('notifyOthersOnDeactivation' in coordinator, 'Closed playback releases the audio session')
    for marker in ['MediaServerHttpError', 'preserveHTTPStatus', 'func pipe(']: require(marker in text('App/Network/HTTPTransport.swift'), 'HTTP status / streaming preservation ' + marker)
    for marker in ['playback_rules', 'playback_runtime']:
        require('probe_' + marker in en and 'probe_' + marker in zh, 'Playback probe localization ' + marker)
    for failure in 'network timeout http missing permission authentication range codec cancelled'.split():
        require('playback_error_' + failure in en and 'playback_error_' + failure in zh, 'Redacted playback status ' + failure)
    tests = text('Tests/ReaderCoreTests/PlaybackTests.swift')
    for group in ['PlaybackRoutingTests', 'PlaybackRetryTests', 'PlaybackGestureTests', 'PlaylistTests', 'SubtitleTests', 'MusicQueueTests']:
        require('class ' + group in tests, 'Playback XCTest group ' + group)
    require((ROOT / 'docs/MILESTONE-3.md').is_file(), 'M3 implementation / verification record')
    print('PASS M3 real dual engines / pinned VLC arm64 / retry / streaming / PiP / music / reader coexistence gates')


def audit_milestone_four(project, info, en, zh):
    required = {
        'Core': 'BackupArchive BackupCrypto BackupValidation BackupPreferences RestorePlan RestoreTransaction MigrationRules PrivacyPolicy ReaderModeProgressStore MilestoneProbes MediaIndex RemotePlaybackIndex',
        'App/Backup': 'BackupService RestoreService BackupSettings RestorePreview',
        'App/Settings': 'PrivacyController',
        'Tests/ReaderCoreTests': 'BackupTests MigrationPrivacyTests HistoryCommitTests ReaderModeProgressTests',
    }
    for folder, names in required.items():
        for name in names.split(): require((ROOT / folder / (name + '.swift')).is_file(), 'M4 source ' + name)
    crypto = text('Core/BackupCrypto.swift')
    for marker in ['canImport(CryptoKit)', 'canImport(CommonCrypto)', 'CCKeyDerivationPBKDF', 'kCCPRFHmacAlgSHA256', '600_000', 'AES.GCM.seal', 'AES.GCM.open', 'authenticating: aad']:
        require(marker in crypto, 'System cryptography ' + marker)
    archive = text('Core/BackupArchive.swift')
    for marker in ['64 * 1024 * 1024', '256 * 1024', 'Data([255])', 'ended', 'validateJSONDepth', 'schemaVersion = 1', 'source.bookmark = Data()']:
        # Chunk end is expressed as an explicit authenticated terminal flag.
        require(marker in archive or (marker == 'Data([255])' and 'terminal ? 255 : 0' in archive), 'Bounded authenticated archive ' + marker)
    transaction = text('Core/RestoreTransaction.swift')
    for marker in ['BackupCrypto.seal', 'BackupCrypto.open', 'restorePrivate(snapshot)', 'retainJournal', 'options: .atomic', 'Set(filenames)']:
        require(marker in transaction, 'Atomic rollback ' + marker)
    restore = text('App/Backup/RestoreService.swift')
    for marker in ['recoverAtLaunch', 'quiesceForRestore', 'freeze(true)', 'RestorePlan.make', 'snapshot(', 'field: .restoreKey', 'retainJournal: true', 'throw BackupFailure.rollback']:
        require(marker in restore, 'Restore transaction integration ' + marker)
    picker = text('App/Backup/BackupSettings.swift')
    for marker in ['UIDocumentPickerViewController', '.fileExporter', 'SecureField', 'RestorePreview', 'payload = value']:
        require(marker in picker, 'Real Files backup UI ' + marker)
    require('lvConfirmationDialog' in text('App/Backup/RestorePreview.swift'), 'Explicit restore confirmation')
    migration = text('Core/MigrationRules.swift')
    for marker in ['preserveOriginals', 'stage1-original-', 'media-migration-v1.done', 'includeHistory', 'MigrationRules']:
        require(marker in migration, 'Legacy migration ' + marker)
    require('store.set(data, forKey: key)' not in text('App/Settings/ReaderPreferences.swift'), 'EPUB paths no longer enter UserDefaults')
    index = text('Core/MediaIndex.swift')
    require('authorization.permits(item)' in index and 'authorization.permits(current)' in index and 'authorization.permitsSearch()' in index, 'Actual history/search/playback commit gates')
    require('authorization.permits($0)' in text('App/Library/LibraryStore.swift'), 'Legacy lastRead commit gate')
    require('historyAuthorization.permitsQueue(queue)' in text('App/Playback/PlaybackCoordinator.swift'), 'Automatic queue persistence obeys history')
    require('transientPlaybackRecords' in text('App/Sources/NetworkWorkspace.swift') and 'historyAuthorization.permits($0.item(source: source))' in text('App/Sources/NetworkWorkspace.swift'), 'Remote playback descriptors remain transient when history is off')
    privacy = text('App/Settings/PrivacyController.swift')
    for marker in ['UIWindow(windowScene:', 'windowLevel = .alert + 1', 'LAContext()', '.deviceOwnerAuthentication']:
        require(marker in privacy, 'Real privacy protection ' + marker)
    app = text('App/LocalViewerReaderApp.swift')
    require('willResignActiveNotification' in app and 'didBecomeActiveNotification' in app, 'Synchronous app-switcher protection lifecycle')
    declared = info['UTExportedTypeDeclarations']
    require(any(item['UTTypeIdentifier'] == 'moe.tarsin.localviewer.backup' for item in declared), 'Portable backup UTI')
    for name in ['MILESTONE-4.md', 'ANDROID-PARITY.md', 'FILE-MANIFEST.md']:
        require((ROOT / 'docs' / name).is_file(), 'M4 user documentation ' + name)
    for probe in ['epub_parser', 'comic_info', 'theme_folders', 'webdav_parser', 'media_catalog', 'range_rules', 'cue_parser', 'subtitle_parser', 'backup_crypto', 'migration', 'smb_framework', 'vlc_framework', 'device_pip', 'device_lock_screen', 'device_hdr', 'device_headphones']:
        require('probe_' + probe in en and 'probe_' + probe in zh, 'M4 bilingual probe ' + probe)
    # All owned defaults must have a strictly typed portable representation.
    preferences = text('Core/BackupPreferences.swift')
    for file in ['App/Settings/ReaderPreferences.swift', 'App/Settings/PlaybackPreferences.swift']:
        defaults = text(file).split('private let store', 1)[0] if file.endswith('ReaderPreferences.swift') else text(file).split('init(', 1)[0]
        keys = re.findall(r'"([a-z_]+)"\s*:', defaults)
        for key in keys: require('"' + key + '"' in preferences, 'Backup preference coverage ' + key)
    require('CryptoKit.framework' in text('project.yml') and 'LocalAuthentication.framework' in text('project.yml'), 'Apple system framework integration')
    require('import CBackupCrypto' in crypto and 'EVP_aes_256_gcm' in text('Support/CBackupCrypto/CBackupCrypto.c'), 'Real Linux crypto interoperability bridge')
    print('PASS M4 authenticated portable backup / atomic rollback / legacy migration / actual privacy commits / offline probes / bilingual resource gates')


def audit_final_fixes():
    lock = text('Core/PrivacyLockMachine.swift')
    for marker in ['case locked, authenticating, unlocked', 'request == generation', 'pendingSuccess', 'state == .unlocked', 'func background()']:
        require(marker in lock, 'Persistent lock state and request generation: ' + marker)
    controller = text('App/Settings/PrivacyController.swift')
    require('var shieldsContent = true' in controller and 'UIApplication.shared.applicationState == .active' in controller, 'First frame and actual foreground privacy protection')
    require('.opacity(privacy.shieldsContent ? 0 : 1)' in text('App/LocalViewerReaderApp.swift'), 'First-frame opaque protection preserves business presentation lifetime')
    require('FolderPreferences.validateKey(key)' in text('Core/BackupValidation.swift'), 'Backup accepts typed UI folder contexts')
    for prefix in ['trash', 'series', 'history', 'library']:
        require('"' + prefix + '"' in text('Core/BrowserRules.swift'), 'Real folder context ' + prefix)
    require('VideoGestureRules.holdRates' in text('Core/BackupPreferences.swift') and 'VideoGestureRules.holdRates' in text('App/Settings/PlaybackSettings.swift'), 'UI and backup share every legal hold speed')
    require('LibraryJournal.matchingImport(' in text('App/Library/LibraryStore.swift'), 'Import and downloaded originals use journalled reattachment')
    persistence = text('Core/AutomaticHistoryPersistence.swift')
    require('permitsNavigation(generation:' in persistence and 'authorization.permits(item, generation:' in persistence, 'Navigation and media tag commits honor originating authorization generation')
    require('NavigationPersistence(' in text('App/Shell/AppRouter.swift') and 'PlaybackTagPersistence(' in text('App/Music/MusicArtwork.swift'), 'Actual navigation/artwork adapters use privacy stores')
    restore = text('App/Backup/RestoreService.swift')
    require(restore.index('RestoreLease.shared.acquire()') < restore.index('await BackupService.capture'), 'Restore acquires exclusive lease before suspension')
    require(restore.index('RestoreTransaction.preflight(') < restore.index('quiesceForRestore()'), 'Capacity preflight precedes session shutdown')
    require('transactionID: record.transactionID' in restore and restore.count('clearIfFinished') >= 3, 'Recovery binds transaction ownership and cleans finished keys')
    network = text('App/Sources/NetworkWorkspace.swift')
    quiesce = network.split('func quiesceForRestore()', 1)[1].split('func endMaintenance()', 1)[0]
    require('hasUnfinishedTasks' in quiesce and 'cancelSource' not in quiesce, 'Restore refuses pending transfers without cancellation')
    require(network.count('PersistentState.read(') >= 4 and network.count('PersistentState.playback(') >= 2, 'Startup and reload use identical validated network readers')
    require('PersistentState.playback(' in text('App/Backup/BackupService.swift'), 'Backup filters legacy orphan playback records like startup')
    require('try Self.validate(next)' in text('Core/ReaderModeProgressStore.swift'), 'Migration checks final merged mode progress before mutation')
    require('verify-ipa-permissions.py' in text('scripts/build-unsigned-ipa.sh'), 'Final packaged IPA permission audit is mandatory')
    print('PASS final-audit lock / real backup inputs / media reattachment / privacy / preflight / key lifecycle / cold reload gates')


def verify_ui_consistency(project, en, zh):
    design = text('App/Theme/LVDesignSystem.swift')
    clean = stripped_swift(design)
    shell = text('App/Shell/AppShell.swift')
    shell_body = swift_body(shell, 'var body: some View')
    library = text('App/Library/LibraryHome.swift')
    collection = text('App/Library/MediaGrid.swift')
    collection_body = swift_body(collection, 'struct MediaCollection: View')
    history = text('App/History/HistoryView.swift')
    local = text('App/Settings/LocalSettings.swift')
    colors = text('Core/ThemeSurfaceRules.swift')
    # UI-01: actual App directory membership, not an unused preview file.
    require('struct LVThemeTokens' in clean and {'path': 'App'} in project['targets']['LocalViewerReader']['sources'], 'UI-01 design system in app target')
    roles = 'background surface surfaceContainerLowest surfaceContainerLow surfaceContainer surfaceContainerHigh surfaceContainerHighest surfaceVariant surfaceDim surfaceBright primary onPrimary primaryContainer secondary secondaryContainer onSecondaryContainer onSurface onSurfaceVariant outline outlineVariant'.split()
    tokens = swift_body(design, 'struct LVThemeTokens')
    require(all('var ' + role + ':' in tokens for role in roles) and 'colors: ThemeColors' in tokens, 'UI-02 complete roles and reader theme contract')
    resolver = swift_body(colors, 'static func resolve(')
    require('ThemeRules.selection(' in resolver and 'ThemeRules.colors(' in resolver and '.mixed(with:' in resolver and 'contrastingText' in stripped_swift(colors), 'UI-03 shared Oklab / selection / contrast')
    require('LVNavigationBar(' in shell_body and 'LVNavigationRail(' in shell_body and 'geometry.size.width >= LVLayout.railBreakpoint' in shell_body, 'UI-04 both navigation layouts wired')
    require('TabView(' not in stripped_swift(shell) or '.toolbar(.hidden, for: .tabBar)' in shell, 'UI-05 native tab bar hidden if used')
    stacks = swift_body(shell, 'private var stacks:')
    require(all(name + '.opacity(' in stacks and '$router.' + name.replace('Stack', 'Path') in shell for name in ['libraryStack', 'browseStack', 'historyStack', 'settingsStack']) and shell.count('NavigationStack(path:') == 4, 'UI-06 four stable independent stacks')
    for source, signature in [(library, 'struct LibraryHome:'), (text('App/Browse/BrowseHome.swift'), 'struct BrowseHome:'), (history, 'struct HistoryHome:'), (local, 'struct LocalSettingsRoot:')]:
        require('LVScreen {' in swift_body(source, signature), 'UI-07 themed root ' + signature)
    require('.toolbar(.hidden, for: .navigationBar)' in design and 'LVCapsuleSearchBar(' in collection_body and 'LVTopAppBar(' in swift_body(local, 'struct LocalSettingsRoot:'), 'UI-08 self drawn root bars hide native navigation')
    require(not any(material in shell_body + swift_body(design, 'struct LVCapsuleSearchBar') + swift_body(design, 'struct LVNavigationBar') for material in ['.regularMaterial', '.thinMaterial']), 'UI-09 opaque themed chrome')
    item = swift_body(design, 'struct LVNavigationItem:')
    require(re.search(r'Capsule\(\)\.fill\([^\n]+\)\.frame\(width: 56, height: 32\)', item) and 'ZStack {' in item and 'LVMaterialIcon(name:' in item, 'UI-10 indicator only behind icon')
    require('searchHeight: CGFloat = 56' in clean and 'navigationHeight: CGFloat = 80' in clean and 'railWidth: CGFloat = 80' in clean and 'frame(height: 40)' in clean, 'UI-11 exact chrome dimensions')
    require(all('.searchable(' not in stripped_swift(text(name)) for name in ['App/Library/MediaGrid.swift', 'App/History/HistoryView.swift', 'App/Music/MusicLibrary.swift']), 'UI-12 no duplicate system search bars')
    require('.segmented' not in stripped_swift(library) and 'Menu {' in library and 'showThemeSelector()' in collection and 'directory_grouping' in library, 'UI-13 original library menu and section headings')
    strips = swift_body(collection, 'private var libraryStrips:')
    require('!recentItems.isEmpty' in strips and '!favoriteItems.isEmpty' in strips and 'LVAddMediaSourceButton(' in collection_body and 'LVPrimaryPillButton(' in swift_body(design, 'struct LVAddMediaSourceButton:'), 'UI-14 conditional shelves and centered primary add')
    empty = swift_body(collection, 'private var emptyState:')
    require('LVEmptyState(' in empty and all('"' + key + '"' in collection for key in ['history_empty', 'directory_empty', 'trash_empty', 'search_no_results']) and 'trash: true' in shell and 'LVList {' in text('App/Library/TrashView.swift'), 'UI-15 independent empty states including actual trash route')
    require(swift_body(local, 'struct LocalSettingsRoot:').count('row(') == 7 and 'LVSettingsGroupCard(' not in swift_body(local, 'struct LocalSettingsRoot:') and 'LVForm {' in text('App/Settings/SettingsView.swift') and 'listRowBackground(theme.background)' in design, 'UI-16 grouped settings and themed form rows')
    for name in ['App/Settings/LocalSettings.swift', 'App/Settings/SettingsView.swift', 'App/Settings/PlaybackSettings.swift',
                 'App/Settings/DiagnosticsView.swift', 'App/Theme/ThemeStore.swift', 'App/Sources/SourceManager.swift',
                 'App/Network/RemoteCatalogView.swift', 'App/Transfers/TransferPanel.swift', 'App/Browse/ArchiveBrowser.swift',
                 'App/Library/TrashView.swift', 'App/Backup/BackupSettings.swift', 'App/Music/MusicPlayerView.swift',
                 'App/Reader/ContentsView.swift', 'App/Reader/ReaderMetadata.swift', 'App/Reader/ReaderHUD.swift', 'App/Video/VideoPlayerView.swift']:
        require(not re.search(r'\b(?:Form|List)\s*[({]', stripped_swift(text(name))), 'UI-16 no unthemed native form/list in ' + name)
    add = swift_body(design, 'struct LVAddMediaSourceButton:')
    source_dialogs = text('App/Sources/SourceAccessDialogs.swift')
    source_rules = text('Core/SourceUIRules.swift')
    host = text('App/Theme/LVDialogHost.swift')
    require('model.showAddMediaSources()' in add and 'LVActionSheet' not in design and 'SourceAccessAction.allCases' in source_dialogs and 'case smb, webDAV, catalog, openList, deviceMedia, deviceMusic, folderMedia, folderFiles, backup, theme' in source_rules and all(token in source_dialogs for token in ['selectingPhotos = true', 'importingAudioOnly = true', 'authorizingLibraryRole = libraryRole', 'selectingBackup = true', 'ThemeSelectorDialog(', 'SourceEditor(']), 'UI-17 ten original source options with real routes')
    require('SelectionRules.eligible(' in collection_body and '.lvConfirmationDialog(' in collection_body and 'LVSelectionBar {' in collection_body, 'UI-18 capability-aware confirmed multiselect')
    require(all(token in collection_body for token in ['historyAuthorization.permitsSearch()', 'historyPolicy.enabled', 'historyPolicy.recordSearches']), 'UI-19 search history authorization')
    mini = text('App/Music/MusicMiniPlayer.swift')
    require('MiniPlayerRules.readerPlacement(' in mini and 'session: playback.music' in shell_body and shell_body.index('MusicMiniPlayer(') < shell_body.index('LVNavigationBar(') and 'theme.surfaceContainerHigh' in mini, 'UI-20 shared session mini-player above navigation')
    editor = swift_body(text('App/Sources/SourceManager.swift'), 'struct SourceEditor:')
    require(all(token in editor for token in ['ScrollView {', 'editorActions', 'SourceUIRules.title(', 'SourceUIRules.smb(', 'SecureField(', 'try await test()', 'workspace.save(', 'workspace.approveAlternate(', '.lvConfirmationDialog(']) and '"network_rebind_confirm"' in text('App/Sources/SourceManager.swift'), 'UI-21 source credential and approval controls')
    require('.lvConfirmationDialog(' in text('App/Backup/RestorePreview.swift') and '.lvConfirmationDialog(' in history and '.lvConfirmationDialog(' in collection_body, 'UI-22 restore / clear / delete confirmations')
    keys = {'add_media_source', 'search_no_results', 'category_empty', 'directory_empty', 'history_empty', 'clear_search', 'theme_preview', 'search_library', 'search_history', 'source_access_folder_media', 'source_access_folder_files', 'network_add_smb', 'catalog_add', 'grid_cards'}
    require(keys <= en.keys() and keys <= zh.keys(), 'UI-23 new copy in both languages')
    require(re.findall(r'Palette\(id: (\d+),', text('Core/PaletteCatalog.swift')) == [str(i) for i in range(1, 70)] and 'if dark && selected == 1 { selected = 2 }' in text('Core/ThemeRules.swift'), 'UI-24 palette IDs and Solarized pairing')
    settings = project['settings']['base']; target = project['targets']['LocalViewerReader']['settings']['base']
    require(settings['SWIFT_VERSION'] == '5.0' and settings['IPHONEOS_DEPLOYMENT_TARGET'] == '16.0' and target['SWIFT_TREAT_WARNINGS_AS_ERRORS'] == 'YES' and target['GCC_TREAT_WARNINGS_AS_ERRORS'] == 'YES', 'UI-25 iOS16 / Swift5 / target Werror')
    require('CFBundleShortVersionString' in design and 'CFBundleVersion' in design and all('LVAppVersion.display' in text(name) and '1.1.0 (5)' not in text(name) for name in ['App/Settings/LocalSettings.swift', 'App/Settings/SettingsView.swift']), 'UI version uses actual bundle metadata')
    for name in ['App/Theme/LVDesignSystem.swift', 'App/Theme/ThemeStore.swift']:
        require(not re.search(r'\.(presentationBackground|presentationCornerRadius)\b', stripped_swift(text(name))), 'UI sheet stays compatible with iOS16.0')
    require('var lightPalette = 0' in text('Core/ThemeRules.swift') and 'var darkPalette = 0' in text('Core/ThemeRules.swift') and 'if id == 0 { return dynamic(config, dark: dark) }' in colors and 'id == 0 && !shifted' not in colors, 'UI-26 independent dynamic default in both modes')
    migration = text('Core/ThemePersistence.swift')
    require(all(token in migration for token in ['migrationKey', 'originKey', 'value == legacyDefault && !explicit', 'saveUser(', 'restored(']) and 'ThemePersistence.restored(defaults)' in text('Core/BackupPreferences.swift'), 'UI-27 one-time exact fingerprint / explicit user / restored configuration')
    require('LVTopCorners()).ignoresSafeArea(edges: .bottom)' in host and 'byRoundingCorners: [.topLeft, .topRight]' in host and 'UIWindow(' not in host and 'content.allowsHitTesting(host.current == nil).accessibilityHidden' in host and '.lvDialogRoot(model.dialogs)' in shell, 'UI-28 root modal host / top-only extending bottom surface / privacy boundary')
    selector = swift_body(text('App/Theme/ThemeStore.swift'), 'struct ThemeSelectorDialog:')
    require(all(token in selector for token in ['ThemeMenuRules.light', 'ThemeMenuRules.dark', 'ThemeMenuRules.move(', 'in: 50...200, step: 10']) and 'browser_grid_cards' in text('App/Theme/ThemeStore.swift') and 'kind: .task, transparent: true' in source_dialogs, 'UI-29 live transparent selector and independent grid cards')
    require('PHPickerViewController' in text('App/Library/PhotoMediaPicker.swift') and 'copyItem(at:' in text('App/Library/PhotoMediaPicker.swift') and 'importPhotoCopies(' in shell and 'libraryRole: role' in text('App/AppModel.swift'), 'UI-30 actual Photos import / Files source role persistence')
    require('static let displayOrder: [HistoryCategory] = [.standard, .galleries, .videos, .music, .ebooks, .files, .opds, .servers, .all]' in text('Core/BrowserRules.swift') and 'HistoryCategory.displayOrder' in history, 'UI-31 display order preserves persisted enum IDs')
    print('PASS UI-01..UI-31 strict original-source theme / precise chrome / four stacks / empty library / all secondary surfaces / preserved actions')


def audit_runtime_diagnostics():
    core = text('Core/RuntimeDiagnostics.swift')
    clean = stripped_swift(core)
    event = swift_body(core, 'struct RuntimeDiagnosticEvent:')
    expected = {
        'seq': 'Int', 'elapsedMs': 'Int', 'subsystem': 'DiagnosticSubsystem', 'protocolKind': 'DiagnosticProtocol',
        'action': 'DiagnosticAction', 'phase': 'DiagnosticPhase', 'outcome': 'DiagnosticOutcome',
        'failureCode': 'DiagnosticFailureCode', 'httpStatus': 'Int?', 'osErrorCode': 'Int?',
        'hostClass': 'DiagnosticHostClass', 'schemeClass': 'DiagnosticSchemeClass', 'portClass': 'DiagnosticPortClass',
        'detailCode': 'DiagnosticDetailCode'
    }
    require(dict(re.findall(r'\blet (\w+): (\w+\??)\s*\n', event)) == expected, 'Runtime event exact typed whitelist; no free text')
    for forbidden in ['UserDefaults', 'FileManager', 'localizedDescription', 'userInfo', 'NSLog', 'print(', 'Date(', 'timeIntervalSince1970']:
        require(forbidden not in clean, 'Runtime diagnostics forbidden persistence / private input: ' + forbidden)
    for token in ['static let capacity = 80', 'NSLock()', '@unchecked Sendable', 'DispatchTime.now()', 'allowedOSCode', '(100...599).contains', 'fileprivate init(seq:', 'func clear()', 'func snapshot()']:
        require(token in core, 'Runtime bounded / numeric / concurrency boundary: ' + token)
    version = text('Core/DiagnosticReport.swift')
    for field in ['appVersion', 'build']:
        literal = re.search(r'let ' + field + r' = ([^\n]+)', version)[1]
        require('let ' + field + ' = ' + literal in core, 'Runtime and offline report version match: ' + field)
    tests = text('Tests/ReaderCoreTests/RuntimeDiagnosticsTests.swift')
    for case in ['HostClassificationNeverReturnsTheHost', 'RingBufferKeepsLatest80InOrder', 'ConcurrentWritesAndSnapshotsAreAtomic', 'ConcurrentClearAndWritesNeverExceedCapacity', 'HTTPAndOSIntegersAreValidatedAtStorageBoundary', 'JSONHasExactWhitelistAndNoSensitiveInput', 'OfflineReportRemainsNineFieldsWhenCombined']:
        require('func test' + case + '(' in tests, 'Runtime XCTest coverage: ' + case)
    for name in ['App/Network/HTTPTransport.swift', 'App/Network/RemoteProvider.swift', 'App/Network/SMBProvider.swift', 'App/Playback/MediaSession.swift', 'App/Playback/AVPlayerEngine.swift', 'App/Backup/BackupService.swift', 'App/Backup/RestoreService.swift', 'App/Backup/BackupSettings.swift']:
        require('recordDiagnostic' in text(name) or 'RuntimeDiagnostics.shared.record' in text(name), 'Runtime actual adapter: ' + name)
    view = text('App/Settings/DiagnosticsView.swift')
    require(all(token in view for token in ['LVSettingsGroupCard(', 'runtime_diagnostics_clear', 'diagnostics_copy_full', '.privacySensitive()', '.markdown(offline: report)']), 'Runtime themed UI / explicit combined copy / clear')
    require('runtime_diagnostics_copy' in text('App/Sources/SourceManager.swift'), 'Connection failure inline diagnostic copy')
    print('PASS runtime diagnostics exact typed whitelist / memory ring / adapters / explicit copy / privacy gates')


def main():
    required = ['README.md', 'LICENSE', 'NOTICE', '.gitattributes', '.gitignore', 'project.yml', 'Package.swift', 'codemagic.yaml', '.github/workflows/ios-unsigned-ipa.yml', 'Config/Info.plist', 'Resources/PrivacyInfo.xcprivacy']
    groups = {
        'Core': 'ReaderRules AutoTurnMachine SpreadLayout LibraryModels LibraryJournal TextNavigation ChapterParser TextDecoder ComicInfoParser ZIPReader DiagnosticReport ProbeFixtures',
        'App': 'LocalViewerReaderApp AppModel',
        'App/Library': 'LibraryStore DocumentPicker LibraryView TrashView ThumbnailService',
        'App/Reader': 'ReaderScreen ReaderSession ReaderCanvas ReaderGestures AutoTurnDriver SpeedPanel ImagePageSource PDFPageSource TextPageSource TextPaginator ContentsView',
        'App/Settings': 'ReaderPreferences SettingsView DiagnosticsService DiagnosticsView',
        'Tests/ReaderCoreTests': 'ReaderRulesTests GestureTests DocumentTests ArchiveTests PrivacyTests LibraryIndexTests'
    }
    required += [f'{folder}/{name}.swift' for folder, names in groups.items() for name in names.split()]
    for name in required: require((ROOT / name).is_file(), 'Missing ' + name)
    print('PASS required file structure')

    parsed = {}
    for name in ['project.yml', 'codemagic.yaml', '.github/workflows/ios-unsigned-ipa.yml']:
        parsed[name] = yaml_subset(text(name))
        try: import yaml
        except ImportError: pass
        else:
            independent = yaml.load(text(name), Loader=yaml.BaseLoader)
            require(isinstance(independent, dict) and independent.keys() == parsed[name].keys(), name + ': independent YAML parser mismatch')
    project = parsed['project.yml']; settings = project['settings']['base']
    require(project['name'] == 'LocalViewerReader', 'Project name')
    for key, expected in {'SWIFT_VERSION': '5.0', 'SWIFT_STRICT_CONCURRENCY': 'minimal', 'IPHONEOS_DEPLOYMENT_TARGET': '16.0', 'MARKETING_VERSION': '1.1.4', 'CURRENT_PROJECT_VERSION': '11', 'TARGETED_DEVICE_FAMILY': '1,2'}.items(): require(settings[key] == expected, key)
    target = project['targets']['LocalViewerReader']
    require([x['path'] for x in target['sources']] == ['App', 'Core', 'Resources'], 'Target file membership')
    require(target['settings']['base']['PRODUCT_BUNDLE_IDENTIFIER'] == 'moe.tarsin.localviewer.ios', 'Bundle ID')
    require(target['settings']['base']['GENERATE_INFOPLIST_FILE'] == 'NO', 'Generated plist conflict')
    actions = parsed['.github/workflows/ios-unsigned-ipa.yml']
    require(actions['on']['push']['branches'] == ['main', 'ios-custom'] and 'workflow_dispatch' in actions['on'], 'Workflow triggers')
    require(actions['jobs']['ipa']['runs-on'] == 'macos-15', 'GitHub runner')
    require(parsed['codemagic.yaml']['workflows']['ios-unsigned-ipa']['environment']['xcode'] == '16.4', 'Codemagic Xcode')
    trigger = parsed['codemagic.yaml']['workflows']['ios-unsigned-ipa']['triggering']
    patterns = [entry['pattern'] for entry in trigger['branch_patterns']]
    require(trigger['events'] == ['push'] and patterns == ['main', 'ios-custom'], 'Codemagic explicit branch push triggers')
    require('Using runner default Xcode' not in text('.github/workflows/ios-unsigned-ipa.yml') and 'exit 1' in text('.github/workflows/ios-unsigned-ipa.yml'), 'Missing Xcode 16.4 fails explicitly')
    print('PASS YAML syntax, target ownership, iOS16 / Swift5 settings and dual-cloud triggers')

    for name in ['Config/Info.plist', 'Resources/PrivacyInfo.xcprivacy']:
        plist = plistlib.loads((ROOT / name).read_bytes())
        require(isinstance(plist, dict), 'Plist root')
    info = plistlib.loads((ROOT / 'Config/Info.plist').read_bytes())
    require(info['LVReaderRulesVersion'] == '1.14.28.1', 'Rules baseline')
    require(info['CFBundleIdentifier'] == '$(PRODUCT_BUNDLE_IDENTIFIER)', 'Info bundle ID')
    require('moe.tarsin.localviewer.cbz' in info['CFBundleDocumentTypes'][0]['LSItemContentTypes'], 'CBZ registration')
    require({key for key in info if 'UsageDescription' in key} == {'NSLocalNetworkUsageDescription', 'NSFaceIDUsageDescription'}, 'Explicit local-network permission whitelist')
    require(info['NSBonjourServices'] == ['_smb._tcp'], 'Real SMB Bonjour discovery declaration')
    require(info['NSAppTransportSecurity'] == {'NSAllowsLocalNetworking': True}, 'ATS local-only exception; no arbitrary loads')
    for language in ['en', 'zh-Hans']:
        permission = strings(f'Resources/{language}.lproj/InfoPlist.strings')
        require(set(permission) == {'NSLocalNetworkUsageDescription', 'NSFaceIDUsageDescription'} and all(permission[key].strip() for key in permission), 'Localized network and Face ID permission copy')
    privacy = plistlib.loads((ROOT / 'Resources/PrivacyInfo.xcprivacy').read_bytes())
    require(privacy['NSPrivacyCollectedDataTypes'] == [] and privacy['NSPrivacyTracking'] is False, 'Privacy declaration')
    for path in (ROOT / 'Resources').rglob('*.json'): json.loads(path.read_text(encoding='utf-8'))
    icon = (ROOT / 'Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png').read_bytes()
    require(icon[:8] == b'\x89PNG\r\n\x1a\n', 'Icon PNG signature')
    require(struct.unpack('>IIBBBBB', icon[16:29]) == (1024, 1024, 8, 2, 0, 0, 0), 'Icon RGB dimensions/alpha')
    cursor = 8; compressed = bytearray(); ended = False
    while cursor < len(icon):
        n = struct.unpack('>I', icon[cursor:cursor+4])[0]; kind = icon[cursor+4:cursor+8]; data = icon[cursor+8:cursor+8+n]
        require(zlib.crc32(kind+data) == struct.unpack('>I', icon[cursor+8+n:cursor+12+n])[0], 'PNG chunk CRC')
        require(kind != b'tRNS', 'Opaque RGB icon has no transparency chunk')
        require(not ended and cursor + n + 12 <= len(icon), 'PNG complete chunk bounds')
        if kind == b'IDAT': compressed.extend(data)
        if kind == b'IEND': require(n == 0, 'PNG empty IEND'); ended = True
        cursor += n + 12
    require(ended and cursor == len(icon), 'PNG complete IEND without trailing bytes')
    raw = zlib.decompress(compressed)
    require(len(raw) == 1024 * (1 + 1024 * 3), 'PNG decoded size')
    pixels = bytearray(); previous = bytearray(3072)
    for y in range(1024):
        method = raw[y * 3073]; row = bytearray(raw[y * 3073 + 1:(y + 1) * 3073])
        require(method in range(5), 'PNG scanline filter')
        for x in range(3072):
            left = row[x - 3] if x >= 3 else 0; above = previous[x]; upper_left = previous[x - 3] if x >= 3 else 0
            if method == 1: predictor = left
            elif method == 2: predictor = above
            elif method == 3: predictor = (left + above) // 2
            elif method == 4:
                estimate = left + above - upper_left
                distances = [abs(estimate - left), abs(estimate - above), abs(estimate - upper_left)]
                predictor = [left, above, upper_left][distances.index(min(distances))]
            else: predictor = 0
            row[x] = (row[x] + predictor) & 255
        pixels.extend(row); previous = row
    require(hashlib.sha256(pixels).hexdigest() == '9fb40b7849344c19aabb48fa0d72b97b0a4ecf2d255cf3a39abaef277a8818d3', 'Original black folder icon exact RGB pixel SHA-256')
    print('PASS plist / privacy XML, asset JSON and real RGB 1024x1024 PNG')

    en, zh = strings('Resources/en.lproj/Localizable.strings'), strings('Resources/zh-Hans.lproj/Localizable.strings')
    require(en.keys() == zh.keys(), 'Bilingual key mismatch')
    for key in en:
        placeholder = r'%(?:\d+\$)?[-+ #0]*(?:\d+|\*)?(?:\.(?:\d+|\*))?(?:hh|ll|h|l|L|z|t|j)?[@diuoxXfFeEgGaAcsp]'
        require(re.findall(placeholder, en[key].replace('%%', '')) == re.findall(placeholder, zh[key].replace('%%', '')), 'Format mismatch ' + key)
        require('???' not in zh[key], 'Encoding corruption ' + key)
    for key, a, b in [('reader_auto_turn_scroll', 'Scroll mode', '滚动模式'), ('reader_auto_turn_page', 'Page mode', '翻页模式'), ('reader_auto_turn_expand', 'Expand speed control', '展开调速面板'), ('reader_auto_turn_line', 'By line', '按行滚动'), ('reader_auto_turn_page_scroll', 'By page', '按页滚动')]:
        require(en[key] == a and zh[key] == b, 'Exact reader copy ' + key)
    print(f'PASS {len(en)} bilingual keys, placeholders and five exact reading labels')

    swift_files = sorted(list((ROOT / 'Core').rglob('*.swift')) + list((ROOT / 'App').rglob('*.swift')) + list((ROOT / 'Tests').rglob('*.swift')))
    sources = [check_swift(path) for path in swift_files]
    require(sum(source.count('@main') for source, _ in sources) == 1, 'Unique app entry')
    package = text('Package.swift')
    require(package.startswith('// swift-tools-version: 5.9'), 'Swift package tools')
    require('.package(' not in package and '.v5' in package and 'path: "Core"' in package, 'Zero runtime dependencies')
    preferences = text('App/Settings/ReaderPreferences.swift')
    for key in ['reader_auto_turn_position', 'image_auto_turn_mode', 'ebook_auto_turn_mode', 'reader_double_tap_action', 'reader_fast_tap', 'pref_double_tap_to_zoom', 'pref_press_hold_zoom', 'pref_last_press_hold_zoom', 'pref_press_hold_zoom_toggle', 'pref_default_reading_mode_key', 'pref_dual_page_landscape', 'pref_landscape_cover_mode', 'pref_dual_page_gap', 'pref_webtoon_landscape_mode', 'pref_pdf_webtoon_landscape_mode', 'pref_webtoon_rtl', 'pref_ebook_charset', 'pref_ebook_font_size', 'pref_ebook_line_height']:
        require('"' + key + '"' in preferences, 'Stable preference ' + key)
    rules = text('Core/ReaderRules.swift')
    require('case scroll = 1, page = 2' in rules and 'floor(clamp(position) * 10_000 + 0.5)' in rules, 'Mode values / Kotlin rounding')
    all_source = '\n'.join(source for source, _ in sources)
    require('compression_stream_process' in all_source and 'COMPRESSION_STATUS_END' in all_source and 'COMPRESSION_STREAM_FINALIZE' in all_source, 'Bounded deflate end check')
    require('externalEntityResolvingPolicy = .never' in all_source and '<!DOCTYPE' in all_source, 'XML external entity boundary')
    print(f'PASS {len(swift_files)} Swift files: delimiters, imports boundary, unique entry, API denylist, rules and parser guards')
    audit_regressions()
    audit_milestone_one(settings, en, zh)
    verify_ui_consistency(project, en, zh)
    audit_milestone_two(project, en, zh)
    audit_milestone_three(project, info, en, zh)
    audit_milestone_four(project, info, en, zh)
    audit_final_fixes()

    report = text('Core/DiagnosticReport.swift')
    expected = {'schema_version','app_version','build','rules_version','build_channel','device_class','system_version','is_physical_device','probes'}
    coding = report.split('enum CodingKeys',1)[1].split('init(',1)[0]
    literals = set(re.findall(r'"([a-z_]+)"', coding))
    # The two implicit names are emitted without raw strings.
    require(literals | {'build','probes'} == expected, 'Report exact field whitelist')
    require('statuses: [Probe: ProbeStatus]' in report and 'private let systemVersion: String' in report, 'Typed report inputs')
    for forbidden in ['localizedDescription','identifierForVendor','deviceName','fileName','filePath','token','password','stackTrace']:
        require(forbidden not in report, 'Forbidden report input ' + forbidden)
    fixtures = text('Core/ProbeFixtures.swift')
    for name in ['stored','deflate','image']:
        raw = base64.b64decode(re.search(r'static let '+name+r' = Data\(base64Encoded: "([^"]+)"', fixtures)[1], validate=True)
        if name != 'image':
            with zipfile.ZipFile(io.BytesIO(raw)) as archive: require(archive.read('probe.txt') == b'hello', 'Embedded ZIP fixture')
    print('PASS diagnostic whitelist and embedded Stored / Deflate / image fixtures')
    audit_runtime_diagnostics()

    installer = text('scripts/install-xcodegen.sh'); build = text('scripts/build-unsigned-ipa.sh')
    checksum = 'a2e905fb68446e9bb4008cdfe2e13e3f176d0cbcca828b71770f8e53fca91b73'
    require('version=2.44.1' in installer and 'checksum='+checksum in installer and 'xcodegen/bin/xcodegen' in installer, 'Pinned generator')
    require(project['options']['minimumXcodeGenVersion'] == '2.44.1', 'Generator version consistency')
    for marker in ['CODE_SIGNING_ALLOWED=NO','CODE_SIGNING_REQUIRED=NO','CODE_SIGN_IDENTITY=""','ARCHS=arm64','DTPlatformName','vtool -show-build','IOS','Payload','unzip -tq','SHA256SUMS.txt','swift test','bash scripts/install-xcodegen.sh']:
        require(marker in build, 'Build guard ' + marker)
    require('test "$xcode_version" = 16.4' in build, 'Shared build strictly enforces Xcode 16.4')
    for name in ['codemagic.yaml','.github/workflows/ios-unsigned-ipa.yml']: require('bash scripts/build-unsigned-ipa.sh' in text(name), 'Shared build script')
    for path in (ROOT / 'scripts').glob('*.sh'):
        raw = path.read_bytes(); require(b'\r' not in raw and not raw.startswith(b'\xef\xbb\xbf'), path.name + ': LF/UTF8')
    print('PASS XcodeGen 2.44.1 SHA-256 pin, shared dual-cloud build and unsigned arm64 IPA guards')

    # Inspect source files only; generated .build/build directories are intentionally ignored on cloud reruns.
    forbidden_extensions = {'.apk','.aab','.kt','.java','.jks','.keystore','.p12','.mobileprovision'}
    files = []
    for directory, dirs, names in os.walk(ROOT):
        dirs[:] = [d for d in dirs if d not in {'.git','.build','build','.swiftpm','__pycache__'} and not d.endswith(('.xcodeproj','.xcworkspace'))]
        for name in names:
            if name == '.git': continue
            path = Path(directory) / name; files.append(path)
            require(path.suffix.lower() not in forbidden_extensions and name not in {'Podfile','Podfile.lock','local.properties','google-services.json'}, 'Foreign artifact ' + str(path.relative_to(ROOT)))
            if path.suffix in {'.swift','.sh','.yml','.yaml','.plist'}:
                content = path.read_text(encoding='utf-8')
                require(not re.search(r'-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----|ghp_[A-Za-z0-9]{30,}|AKIA[A-Z0-9]{16}', content), 'Secret material')
    tests = sum(len(re.findall(r'func test\w+\(', path.read_text(encoding='utf-8'))) for path in (ROOT / 'Tests').rglob('*.swift'))
    print(f'PASS source hygiene: {len(files)} files; {tests} Swift test methods registered (execution requires Swift)')
    print(f'PASS verify-ios: {CHECKS} checks; structural verification only, macOS swift test / xcodebuild still required')


if __name__ == '__main__':
    try:
        main()
    except (ValueError, KeyError, IndexError, OSError, json.JSONDecodeError, plistlib.InvalidFileException, binascii.Error) as error:
        print('FAIL verify-ios: ' + str(error), file=sys.stderr)
        sys.exit(1)
