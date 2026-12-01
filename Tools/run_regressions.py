#!/usr/bin/env python3
"""Run production pure Swift parsing/matching/selection against fixtures, without MusicKit access.
Framework data types are replaced by fixtures; production algorithms are extracted unchanged.
Run: python3 Tools/run_regressions.py
On-device model/catalog checks live in Settings > Debug Test Lab.
"""
from pathlib import Path
import re
import subprocess
import tempfile
import sys

root = Path(__file__).resolve().parents[1] / 'MixtapeBuilder'
def read(path): return (root / path).read_text()
def strip_macros(text):
    return '\n'.join(line for line in text.splitlines() if not line.startswith('import FoundationModels') and not line.lstrip().startswith(('@Guide', '@Generable')))

stubs = '''
import Foundation
struct MusicItemID: Hashable, Sendable { var rawValue: String }
struct Artist: Sendable { var id: MusicItemID; var name: String }
struct Song: Sendable { var id: MusicItemID; var artistName: String; var title: String; var releaseDate: Date? = nil; var artists: [Artist]? = nil; var isrc: String? = nil }
struct BlockList { static let shared = BlockList(); func reason(for song: Song) -> String? { nil } }
enum AppSettings {
 static let defaultSongCount = 40
 enum Familiarity { case balanced, familiar, discovery }
 static let familiarity = Familiarity.balanced
}
enum DebugContext { static let trace: String? = nil }
func log(_ text: String) {}
struct RequestParser { enum Engine { case onDevice, rules, privateCloud } }
'''
parser = read('Services/RequestParser.swift')
sanitizer = parser[parser.index('    /// Drop anything'):parser.index('/// Deterministic fallback parser.')].rstrip().rsplit('}', 1)[0]
stubs = stubs.replace('struct RequestParser { enum Engine { case onDevice, rules, privateCloud } }', 'struct RequestParser { enum Engine { case onDevice, rules, privateCloud }\n' + sanitizer + '\nfunc checkSanitize(_ request: MixRequest, text: String) -> MixRequest { sanitize(request, original: text) }\n}')
rules = parser.split('enum RulesParser {', 1)[1]
candidate = read('Models/Candidate.swift').split('struct MixResult:')[0].replace('import MusicKit', '')
ranker = read('Services/Ranker.swift').split('    /// Asks the model')[0].replace('import MusicKit', '').replace('import FoundationModels', '') + '\n}\n'
tests = r'''
var checks = 0
func check(_ okay: Bool, _ label: String) {
 checks += 1
 if !okay { print("FAIL: \(label)"); exit(1) }
}
func equal(_ a: [String], _ b: [String]) -> Bool { Set(a.map(ArtistIdentity.normalize)) == Set(b.map(ArtistIdentity.normalize)) }
for test in LabCase.regressionFixtures.filter({ $0.text != "upbeat jazz" }) {
 let actual = RulesParser.parse(test.text)
 check(equal(actual.seedArtists, LabCase.values(test.artists)), "artists: \(test.text) got \(actual.seedArtists)")
 check(equal(actual.genres, LabCase.values(test.genres)), "genres: \(test.text)")
 check(equal(actual.moods, LabCase.values(test.moods)), "moods: \(test.text)")
 check(equal(actual.excludedArtists, LabCase.values(test.exclusions)), "exclusions: \(test.text)")
 check(actual.includeSimilar == test.similar, "intent: \(test.text)")
}
check(RulesParser.parse("songs by No Doubt").seedArtists == ["No Doubt"], "No Doubt is not an exclusion")
check(ArtistIdentity.isSpellingVariant("Regina Spector", "Regina Spektor"), "Regina spelling repair")
check(!ArtistIdentity.isSpellingVariant("Tori Amos", "Tori Kelly"), "Reject shared first name")
check(!ArtistIdentity.isSpellingVariant("Tori", "Tori Amos"), "Reject truncated name")
check(!ArtistIdentity.isSpellingVariant("Tape", "Tame"), "Do not fuzzy match short one-word acts")
let transcript = "make me a mix tape with artists like tori amos, regina spector, and brandi carlile"
var model = RulesParser.parse(transcript)
model.seedArtists = ["Tape", "Tori", "Regina Spektor", "Brandi Carlile"]
let sanitized = RequestParser().checkSanitize(model, text: transcript)
check(equal(sanitized.seedArtists, ["Tori Amos", "Regina Spector", "Brandi Carlile"]), "Sanitize full names, repaired spelling, filler Tape")
check(RequestParser().checkSanitize(RulesParser.parse("songs by Tape"), text: "songs by Tape").seedArtists == ["Tape"], "Keep explicit Tape through sanitizer")
var request = RulesParser.parse("artists like Tori Amos, Regina Spector, and Brandi Carlile")
request.songCount = 24
var pool: [Candidate] = []
func add(_ name: String, _ count: Int, seed: Bool = false) {
 for index in 0..<count {
  let id = MusicItemID(rawValue: "\(name)-\(index)")
  let song = Song(id: id, artistName: name, title: "Track \(index)")
  pool.append(Candidate(song: song, source: seed ? .seedTopSong : .similarTopSong, rank: index, sourceArtistID: name, referenceName: name))
 }
}
for name in request.seedArtists { add(name, 8, seed: true) }
add("PJ Harvey", 14)
for index in 1...8 { add("Neighbor \(index)", 8) }
let result = Ranker().rank(pool, signals: [:], request: request)
check(result.count == 24, "Expanded pool fills 24")
check(Dictionary(grouping: result, by: \.artistKey).values.allSatisfy { $0.count <= 2 }, "Hard artist cap")
for seed in request.seedArtists { check(result.contains { $0.referenceName == seed }, "Seed coverage: \(seed)") }
check(Set(result.map(\.id)).count == result.count, "Unique IDs")
check(zip(result, result.dropFirst()).allSatisfy { $0.artistKey != $1.artistKey }, "No adjacent artists")
check(Ranker().rank(pool, signals: [:], request: request).map(\.id) == result.map(\.id), "Reproducible ordering")
request.excludedArtists = ["PJ Harvey"]
check(!Ranker().rank(pool, signals: [:], request: request).contains { $0.artistName == "PJ Harvey" }, "Exclusion")
let sparse = Ranker().rank(Array(pool.prefix(8)), signals: [:], request: request)
check(sparse.count == 2, "Shortfall preserves cap")
var solo = RulesParser.parse("songs by Tori Amos"); solo.songCount = 8
check(Ranker().rank(Array(pool.prefix(8)), signals: [:], request: solo).count == 8, "Single artist exception")
// The same artist from an ID-backed seed and a name-only playlist still shares one cap.
var mixed = Array(pool.prefix(8)); mixed[2].sourceArtistID = nil
check(Ranker().rank(mixed, signals: [:], request: request).count == 2, "Mixed source identity cap")
var recordingA = Song(id: MusicItemID(rawValue: "recording-a"), artistName: "Tori Amos", title: "Song", isrc: "SAME-RECORDING")
var recordingB = recordingA; recordingB.id = MusicItemID(rawValue: "recording-b"); recordingB.title = "Song (Remastered)"
let versions = [Candidate(song: recordingA, source: .seedTopSong, rank: 0), Candidate(song: recordingB, source: .seedTopSong, rank: 1)]
check(Ranker().rank(versions, signals: [:], request: solo).count == 1, "Recording ID deduplication")
let newSuite = LabCase.fixtures
check(newSuite.count == 11, "Broad suite size")
check(!newSuite.contains { $0.text == "upbeat jazz" }, "Retire upbeat jazz")
check(newSuite[0].text.contains("runnaways") && newSuite[0].text.contains("interuptors"), "Keep original dictation errors")
check(Set(newSuite.map(\.id)).count == newSuite.count, "Stable unique fixture IDs")
check(newSuite.map(\.id) == LabCase.fixtures.map(\.id), "Repeatable fixture IDs")
let migrated = LabCase.upgrading(LabCase.regressionFixtures)
check(migrated.map(\.id) == newSuite.map(\.id), "Upgrade untouched legacy cases")
var edited = LabCase.regressionFixtures[0]; edited.artists = "My correction"
let custom = LabCase(text: "custom query", expectationsEnabled: false)
let preserved = LabCase.upgrading([edited, custom] + LabCase.regressionFixtures)
check(preserved.contains { $0.id == edited.id && $0.artists == "My correction" }, "Preserve edited case")
check(preserved.contains { $0.id == custom.id }, "Preserve custom case")
let oldJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(custom)) as! [String: Any]
let legacyData = try JSONSerialization.data(withJSONObject: oldJSON.filter { !["name", "listeningGoals", "expectedDecades", "expectedCount", "expectedHits"].contains($0.key) })
check(try JSONDecoder().decode(LabCase.self, from: legacyData).name == nil, "Read older saved schema")
print("PASS: \(checks) production-algorithm regression checks")
if CommandLine.arguments.contains("--broad") {
    for test in newSuite.prefix(8) {
        let results = test.checks(for: RulesParser.parse(test.text))
        let failures = results.filter { !$0.passed }.map(\.field)
        print("BROAD RULES BASELINE | \(test.displayName) | \(results.count - failures.count)/\(results.count) | failing: \(failures.joined(separator: ", "))")
    }
}
'''
source = '\n'.join([stubs, strip_macros(read('Models/MixRequest.swift')), read('Services/ArtistIdentity.swift'), 'enum RulesParser {' + rules, read('Models/LabModels.swift'), candidate, ranker, tests])
with tempfile.TemporaryDirectory(prefix='mixtape-regression-') as temporary:
    path = Path(temporary) / 'checks.swift'
    path.write_text(source)
    subprocess.run(['xcrun', 'swift', '-module-cache-path', str(Path(temporary)/'cache'), str(path)] + sys.argv[1:], check=True)
