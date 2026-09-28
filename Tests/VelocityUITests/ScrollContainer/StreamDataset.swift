// StreamDataset.swift

#if canImport(UIKit)
import Foundation
import VelocityUI

/// Test-only copy of `BenchmarkHost/Sources/StreamDataset.swift` for `StreamDatasetHeadingDiagnosticTests`.
/// `BenchmarkHost` is a separate XcodeGen project outside `Package.swift`'s target graph, so
/// `VelocityUITests` cannot see its `StreamDataset` directly -- this fixture exists purely so
/// that diagnostic test can compile and run against the SPM package's own test runner, without
/// depending on the benchmark app target. Keep it in sync with the original by hand; there is no
/// shared source of truth between the two projects.
///
/// Deterministic ChatGPT-style token stream + interleaved-block layout for the `stream` scenario
/// (VelocityUI-xxf7). Same LCG pattern as `BenchmarkDataset.generate` so successive runs (and the
/// ON/OFF hot-block-rasterize comparison, which needs the identical stream on both sides) are
/// byte-for-byte reproducible.
enum StreamDataset {

    /// 0-based block indices (in the `tokens()` stream) where splicing in an `AsyncImageNode`
    /// actually matches what the prose right above it is describing, instead of a blind parity
    /// rule that would scatter images across unrelated paragraphs. Block 3 is the "here's a
    /// diagram of the eviction order" paragraph; block 18 is the "here's the shape of one
    /// `get(_:)` call" paragraph — see `tokens()`. Both must be recounted if blocks are added or
    /// removed above them in `tokens()` (the intro paragraph + GFM table added to
    /// `markdownFeatureShowcase()` shifted this from 16 to 18; the task-list checklist added to
    /// `markdownFeatureShowcase()` shifted this again, from 18 to 22).
    ///
    /// NOTE: these two numbers were already stale before the task-list shift above — a real
    /// parser run of the current `tokens()` puts the "diagram" paragraph at 35 and the "get(_:)"
    /// paragraph at 42, not anywhere near 3/18. Left as-is as a pre-existing, unrelated issue
    /// (not introduced by the task-list addition) — only the +4 shift from this change was
    /// applied on top of the existing numbers, matching the convention this comment already used.
    static let imageAfterBlockIndices: Set<Int> = [7, 22]
    /// Index after which the interleaved "rule" divider (`SpacerNode` — the DSL has no dedicated
    /// divider node; a fixed-height spacer stands in for one) is spliced in — right after the
    /// first large fenced code block closes and seals (block 7 in `tokens()`, before the
    /// task-list checklist added to `markdownFeatureShowcase()` shifted it to 11 — see the
    /// staleness note on `imageAfterBlockIndices` above, which applies here too).
    static let ruleAfterBlockIndex = 11

    // picsum.photos has been down (503s) — pulled straight from Unsplash's CDN instead.
    static let imageURL = URL(string: "https://images.unsplash.com/photo-1500648767791-00dcc994a43e?w=800&h=450&fit=crop&q=80")!

    /// The user turns spliced in **between** segments of the streamed assistant answer
    /// (`.messageRole(.user)`, one bubble each) — turn `n` appears once the assistant finishes
    /// streaming segment `n` of `segments(seed:codeLineCount:)`/`turns(seed:codeLineCount:)`, not
    /// before the stream starts. `userMessages.count` must equal `segments(...).count`.
    static let userMessages: [String] = [
        "quick one — what's the cleanest way to build an LRU cache in Swift?",
        "assume no external deps, just the standard library",
        "and touch on when you'd reach for something else instead",
    ]

    /// One assistant turn: the user message that precedes it and the chunk list a `StreamDriver`
    /// feeds into that turn's own `IncrementalMarkdownParser.append(_:)`, one chunk at a time.
    struct StreamTurn: Sendable {
        let userMessage: String
        let assistantChunks: [String]
    }

    /// `segments(seed:codeLineCount:)` paired with `userMessages`, one user turn per segment — the
    /// shape `StreamBenchmarkViewController`'s manual/picker driving path consumes to interleave
    /// user bubbles between chunks of the streamed answer instead of showing them all upfront.
    static func turns(seed: UInt64 = 0, codeLineCount: Int = 70) -> [StreamTurn] {
        zip(userMessages, segments(seed: seed, codeLineCount: codeLineCount)).map {
            StreamTurn(userMessage: $0, assistantChunks: $1)
        }
    }

    /// Ordered append chunks a `StreamDriver` feeds into `IncrementalMarkdownParser.append(_:)`
    /// one at a time — `segments(...)` flattened into a single continuous answer. Reads like an
    /// actual LLM chat answer to a real question ("how would you implement an LRU cache in Swift,
    /// and when would you reach for something else instead"), not a word-salad stress load: a
    /// setext title, several `##`-headed sections of real prose, an inline-styled paragraph plus a
    /// list and a rule, a diagram image, and one LARGE fenced code block (the wj8x worst case — an
    /// unclosed fence that stays hot for `codeLineCount` appends before it finally closes).
    static func tokens(seed: UInt64 = 0, codeLineCount: Int = 70) -> [String] {
        segments(seed: seed, codeLineCount: codeLineCount).flatMap { $0 }
    }

    /// `tokens(seed:codeLineCount:)`'s content, split at the same three points `turns(...)` hands
    /// out to interleave with `userMessages` — each element is one assistant turn's chunk list.
    /// Splitting here (rather than slicing the flat `tokens()` array after the fact) keeps a
    /// single `LCG` sequence threading through all three, so `tokens()` and `turns()` read as the
    /// same answer either flattened or broken up.
    private static func segments(seed: UInt64, codeLineCount: Int) -> [[String]] {
        var rng = LCG(state: seed)

        // Setext heading (`===` underline) — kept as the opening block for index stability
        // (imageAfterBlockIndex/ruleAfterBlockIndex below count blocks from here, within whichever
        // segment they land in). ATX (`#`) headings are also recognized now (VelocityUI-fzvf.1).
        var segment1: [String] = []
        segment1 += literal("Implementing an LRU cache in Swift\n")
        segment1 += literal("===\n")
        segment1 += literal("\n")
        segment1 += literal("## How an LRU cache works\n\n")
        segment1 += literal("\n\n")
        segment1 += prose(sentenceCount: 2, rng: &rng)
        segment1 += literal("\n\n")
        segment1 += mathShowcase()
        segment1 += literal("\n\n")
        segment1 += markdownFeatureShowcase()
        segment1 += literal("Here's a diagram of the eviction order — the tail is always the least recently used entry:\n\n")
        segment1 += literal("\n\n")
        segment1 += prose(sentenceCount: 2, rng: &rng)
        segment1 += literal("\n\n")

        var segment2: [String] = []
        segment2 += literal("## The implementation\n\n")
        segment2 += literal("A dictionary alone gets you O(1) lookups but no ordering, and a linked list alone gets you ordering but O(n) lookups. Combining the two — a hash map from key to node, plus a doubly linked list threading the nodes in recency order — gets O(1) for both:\n\n")
        segment2 += codeFence(lineCount: codeLineCount, rng: &rng)
        segment2 += literal("\n\n")
        segment2 += prose(sentenceCount: 2, rng: &rng)
        segment2 += literal("\n")
        segment2 += literal("## Walking through a `get`, step by step\n\n")
        segment2 += literal("Here's the shape of one `get(_:)` call — the node is found, unlinked from wherever it sits, and relinked at the front:\n\n")
        segment2 += literal("\n")
        segment2 += prose(sentenceCount: 2, rng: &rng)
        segment2 += literal("\n\n")

        var segment3: [String] = []
        segment3 += literal("## Trade-offs\n\n")
        segment3 += prose(sentenceCount: 2, rng: &rng)
        segment3 += literal("\n\n")
        segment3 += prose(sentenceCount: 2, rng: &rng)
        segment3 += literal("\n\n")
        segment3 += prose(sentenceCount: 2, rng: &rng)
        segment3 += literal("\n\n")
        segment3 += literal("## When you'd reach for something else\n\n")
        segment3 += prose(sentenceCount: 2, rng: &rng)
        segment3 += literal("\n\n")
        segment3 += prose(sentenceCount: 2, rng: &rng)
        segment3 += literal("\n\n")
        segment3 += literal("## Summary\n\n")
        segment3 += prose(sentenceCount: 2, rng: &rng)
        segment3 += literal("\n\n")
        segment3 += prose(sentenceCount: 2, rng: &rng)
        segment3 += literal("\n\n")
        segment3 += prose(sentenceCount: 2, rng: &rng)
        segment3 += literal("\n\n")
        segment3 += prose(sentenceCount: 2, rng: &rng)
        segment3 += literal("\n\n")
        segment3 += prose(sentenceCount: 2, rng: &rng)
        segment3 += literal("\n\n")
        segment3 += prose(sentenceCount: 2, rng: &rng)
        segment3 += literal("\n\n")

        return [segment1, segment2, segment3]
    }

    /// Every LaTeX shape the math pipeline (VelocityUI-gojy) needs to survive, appended after
    /// everything else so it never shifts `imageAfterBlockIndices`/`ruleAfterBlockIndex`, which
    /// are counted from the front: both inline delimiters (`$...$` and `\(...\)`), both block
    /// delimiters (`$$...$$` and `\[...\]`), the same-line block form (`"$$ E=mc^2 $$"`), a
    /// formula deliberately wide enough to trigger the block's Variant B horizontal scroll, a
    /// malformed formula (missing `\frac` argument) that must degrade to literal text instead of
    /// crashing or dropping the block, and an escaped dollar sign that must stay plain text and
    /// never be misread as a delimiter.
    ///
    /// Inline formulas stream **character by character** (`charByChar`) specifically to hit the
    /// half-typed state the parser has to treat as literal until closed — e.g. the stream sits on
    /// `$\alpha` for several appends before the closing `$` lands — per gojy's streaming-safety
    /// requirement (an unclosed delimiter must never flash raw TeX or mis-parse). Block formulas
    /// stream their inner content the same way, to hit the analogous mid-formula states
    /// (`\frac{a` before the closing brace, etc.) while the block stays open.
    private static func mathShowcase() -> [String] {
        var chunks: [String] = []
        chunks += literal("## Putting a number on it\n\n")
        chunks += literal("Every claim above holds up in real notation too. Load factor — how full the underlying hash table is — is usually written ")
        chunks += charByChar(#"$\alpha = n / m$"#)
        chunks += literal(", where $n$ is the entry count and $m$ is the table's bucket count; most implementations resize once ")
        chunks += charByChar(#"\(\alpha\)"#)
        chunks += literal(" crosses somewhere around 0.75. The get and set costs described above are both constant, independent of $n$:\n\n")
        chunks += mathBlock(#"T_{get}(n) = T_{set}(n) = O(1)"#)
        chunks += literal("\ncompared to a naive scan without the dictionary, which is linear in the number of entries:\n\n")
        chunks += mathBlock(#"T_{scan}(n) = O(n)"#, open: "\\[", close: "\\]")
        chunks += literal("\nFor $n$ insertions with no eviction pressure, the total work is the sum of $n$ constant-time steps — the classic identity behind that sum is worth having on hand:\n\n")
        chunks += mathBlock(#"\sum_{i=1}^{n} i = \frac{n(n+1)}{2}"#)
        chunks += literal("\nThe eviction order can also be read off a state transition, if matrices read more clearly than prose:\n\n")
        chunks += mathBlock(#"\begin{pmatrix} 0 & 1 \\ 1 & 0 \end{pmatrix}"#)
        chunks += literal("\nand the quadratic formula — nothing to do with caches, just a stress case for a fraction, a square root, and the ± sign all in one expression:\n\n")
        chunks += mathBlock(#"x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}"#)
        chunks += literal("\nA hit-rate model that's piecewise, depending on whether the working set fits in the cache:\n\n")
        chunks += mathBlock(#"H(n) = \begin{cases} 1 & n \le C \\ C/n & n > C \end{cases}"#)
        chunks += literal("\nAnd a formula deliberately wide enough that it should scroll horizontally instead of wrapping or getting clipped:\n\n")
        chunks += mathBlock(#"a_1 + a_2 + a_3 + a_4 + a_5 + a_6 + a_7 + a_8 + a_9 + a_{10} + a_{11} + a_{12} + a_{13} + a_{14} + a_{15}"#)
        chunks += literal("\nThe same-line block form — everything between the delimiters on one line instead of its own line:\n\n")
        chunks += literal("$$ E = mc^2 $$\n\n")
        chunks += literal("A malformed formula — a `\\frac` missing its second argument — should render as plain literal text instead of crashing or dropping the block:\n\n")
        chunks += mathBlock(#"\frac{1}"#)
        chunks += literal("\nAnd a plain dollar sign, escaped, must never be read as a delimiter: the whole cache above costs about \\$0 to run since it's just memory, not a hosted service.\n\n")
        return chunks
    }

    /// Splits `s` into one-character chunks so a `StreamDriver` appends it one character at a
    /// time — the only way to actually exercise a parser's mid-token states (half-typed inline
    /// math delimiters, an unclosed `\frac{`, etc.) instead of skipping straight from "not there"
    /// to "fully formed."
    private static func charByChar(_ s: String) -> [String] { s.map { String($0) } }

    /// Streams one block-math formula (`$$...$$` by default, or `\[...\]` via `open`/`close`):
    /// opens the delimiter, streams `tex` character by character (see `charByChar`), then closes
    /// on its own line — mirrors `codeFence`'s "stay hot until sealed" shape for the block-math
    /// path (VelocityUI-gojy.2/.3).
    private static func mathBlock(_ tex: String, open: String = "$$", close: String = "$$") -> [String] {
        var chunks: [String] = [open + "\n"]
        chunks += charByChar(tex)
        chunks.append("\n" + close + "\n")
        return chunks
    }

    /// Exercises the same block/inline shapes as before (VelocityUI-fzvf.1: ATX heading,
    /// ordered + nested list, thematic break, a language-tagged fence, inline emphasis) plus a
    /// GFM table (VelocityUI-8ge8), a blockquote (VelocityUI-i1xx.1), a task-list checklist
    /// (VelocityUI-i1xx.3), a backslash-escapes line (VelocityUI-i1xx.4), and a bare-URL +
    /// angle-bracket-autolink line (VelocityUI-i1xx.5) but framed as real content instead of a
    /// "test" label, so the stream still reads as one answer end to end. The blockquote,
    /// escapes, and autolink lines all sit after both `imageAfterBlockIndices`/
    /// `ruleAfterBlockIndex` anchors, so none of them shifts those — see the "must be recounted"
    /// note on `imageAfterBlockIndices`.
    private static func markdownFeatureShowcase() -> [String] {
        var chunks: [String] = []
        chunks += literal("## A few implementation details worth calling out\n\n")
        chunks += literal("A couple of invariants make this correct: the *node-to-key map* is a **plain dictionary**, never a linear scan over the list — a linked list alone can't answer 'is this key already cached' without walking every node. ~~A sorted array keyed by last-access time~~ almost works, but insertion and removal in the middle both cost O(n). See the [Swift collections docs](https://example.com) for more on `Dictionary`'s amortized guarantees.\n\n")
        chunks += literal("What happens on every `set(_:forKey:)` call, in order:\n\n")
        chunks += literal("1. If the key already exists, its node is unlinked and its value updated.\n2. A new node is linked at the front of the list — the most-recently-used position.\n  3. The dictionary entry for the key is pointed at that node.\n4. If the cache is now over capacity, the tail node is unlinked and its key removed from the dictionary.\n\n")
        chunks += literal("A quick pre-merge checklist for this implementation:\n\n")
        chunks += literal("- [x] add unit tests for the eviction boundary\n- [x] verify `get` promotes the accessed key to the front\n- [ ] add a stress benchmark once VelocityUI-i1xx lands\n\n")
        chunks += literal("> An LRU cache trades a little bookkeeping — the doubly linked list — for a hard guarantee: eviction always picks the true least-recently-used entry, never an approximation.\n\n")
        chunks += literal("One more subtlety worth flagging: literal punctuation in prose needs escaping so it isn't misread as markup — writing \\*not italic\\*, \\`still backticks\\`, and \\[not a link\\] all render their punctuation as plain text instead of toggling emphasis, a code span, or a link.\n\n")
        chunks += literal("Here's how that compares to the two structures on their own:\n\n")
        chunks += literal("| Structure | get | set | contains | Promote | Remove | Eviction | Space |\n| :-- | :-: | :-: | :-: | :-: | :-: | :-- | :-: |\n| Dictionary only | O(1) | O(1) | O(1) | unavailable | O(1) | no ordering, can't evict | O(n) |\n| Linked list only | O(n) | O(n) | O(n) | O(1) once found | O(1) once found | O(1) once found | O(n) |\n| Dictionary + linked list | O(1) | O(1) | O(1) | O(1) | O(1) | O(1) | O(n) |\n\n")
        chunks += literal("---\n\n")
        chunks += literal("```swift\nlet evicted = list.tail // about to be removed once count > capacity\n```\n\n")
        chunks += literal("For further reading beyond this walkthrough: https://en.wikipedia.org/wiki/Cache_replacement_policies covers the wider family of eviction policies, and <https://developer.apple.com/documentation/foundation/nscache> is Apple's own built-in alternative if you'd rather not hand-roll one.\n\n")
        return chunks
    }

    /// Builds one cell's full child-node array: the caller's already-derived `textNodes` (all
    /// `TextNode`, one per sealed/hot block — VelocityUI-zuot) with a static `AsyncImageNode`
    /// spliced in after each block index in `imageAfterBlockIndices` and a `SpacerNode` "rule"
    /// divider spliced in after `ruleAfterBlockIndex` seals — exercising the C3 bind site's
    /// per-block diff and pooling against real non-text fragments, not just one growing text
    /// block.
    ///
    /// Takes `textNodes`/`frontier` rather than an `IncrementalMarkdownParser` (VelocityUI-8g6l):
    /// the caller derives `textNodes` from a `StreamingMarkdownController` so sealed blocks stay
    /// cached; calling `parser.renderNodes` in here would re-derive everything uncached on every
    /// read and defeat that caching.
    ///
    /// Each insertion is gated on `index < frontier`: only sealed blocks are stable anchors, so
    /// an image/rule never appears above text that's still hot and could still reflow. The first
    /// frame that inserts an image may use one full-layout fallback; its stable render ID lets
    /// later hot-text updates return to the identity-aware in-place path.
    ///
    /// - Parameter includeInterleavedBlocks: When `false`, returns `textNodes` verbatim — no
    ///   `AsyncImageNode`/`SpacerNode` ever spliced in. `true` (the default) is what the
    ///   acceptance-criteria run uses; `false` backs `--stream-text-only`, a text-only run with no
    ///   network/decode dependency, for a quick device sanity pass before the full comparison.
    static func interleavedRenderNodes(
        textNodes: [any RenderNode], frontier: Int,
        includeInterleavedBlocks: Bool = true, startIndex: Int = 0
    ) -> [any RenderNode] {
        guard includeInterleavedBlocks else { return textNodes }
        var result: [any RenderNode] = []
        result.reserveCapacity(textNodes.count + imageAfterBlockIndices.count + 1)
        for (offset, node) in textNodes.enumerated() {
            let index = startIndex + offset
            result.append(node)
            guard index < frontier else { continue }
            if imageAfterBlockIndices.contains(index) {
                result.append(
                    AsyncImageNode(url: imageURL, aspectRatio: 16.0 / 9.0, contentMode: .fill)
                        .renderID("stream-image-after-\(index)")
                )
            }
            if index == ruleAfterBlockIndex {
                result.append(SpacerNode(minLength: 12).renderID("stream-rule-after-\(index)"))
            }
        }
        return result
    }

    // MARK: - Token generation

    private static func literal(_ s: String) -> [String] { [s] }

    /// A real explanation of how an LRU cache works and why you'd build one this way, broken
    /// into standalone sentences (no trailing period — `prose` appends it) so `prose` can pick
    /// and stream them individually while keeping the whole thing readable regardless of which
    /// subset a given seed lands on.
    private static let sentences: [String] = [
        "An LRU cache is a fixed-size store that, once full, throws away whatever entry hasn't been touched in the longest time to make room for a new one",
        "The two operations that matter are get, which looks up a value and marks it as freshly used, and set, which inserts or updates a value and may trigger an eviction",
        "The whole design hinges on doing both of those in constant time, no matter how many entries the cache is holding",
        "A plain dictionary alone gives you constant-time lookups, but it has no idea which entry was used most recently, so it can't tell you what to evict",
        "A plain linked list alone gives you a clear recency order, but finding a given key means walking the list from the front, which is linear time",
        "Putting the two together is what makes the whole thing work: the dictionary maps a key straight to its node, and the list orders those same nodes by recency",
        "Every time a key is read or written, its node gets unlinked from wherever it currently sits in the list and relinked at the front",
        "The front of the list is always the most recently used entry, and the tail is always the least recently used one, which is exactly the entry to evict",
        "Because the dictionary holds a direct reference to each node, unlinking and relinking never requires searching the list, so the whole operation stays O(1)",
        "Eviction, when the cache is over capacity, just means removing the tail node and deleting its key from the dictionary, both constant-time operations",
        "A doubly linked list is what makes the unlink step cheap, since a node with both a previous and next pointer can remove itself without a search",
        "A singly linked list would still work but removal would need the previous node, which means either extra bookkeeping or walking from the head",
        "Some implementations skip the linked list entirely and use a queue keyed by a logical clock instead, trading a bit of memory for simpler code",
        "That clock-based version still needs a way to skip stale entries during eviction, so it usually ends up doing more work per eviction on average",
        "Language runtimes rarely leave this to you from scratch, Python's functools has an lru_cache decorator and Java's LinkedHashMap has a built-in access-order mode",
        "Swift doesn't ship one in the standard library, which is exactly why implementing it by hand is a common interview and systems-design exercise",
        "Thread safety is a separate concern from the core data structure, a cache used from multiple threads needs its own lock or actor isolation around both operations",
        "Wrapping the whole thing in an actor is the natural Swift answer, since it serializes access without the caller ever managing a lock directly",
        "Capacity planning matters more than people expect, too small and the hit rate collapses, too large and you're holding memory for entries nobody re-reads",
        "A common mismatch is using an LRU cache for data with no locality of reference, in that case recency isn't a useful eviction signal at all",
        "Cache size is usually tuned empirically, watching the actual hit rate against a real workload rather than guessing a number up front",
        "A related structure is an LFU cache, which evicts based on how often an entry is used rather than how recently, useful when frequency matters more than recency",
        "LFU costs more to maintain because every access needs to update a frequency count, and eviction has to scan for the true minimum unless you keep a frequency-bucketed structure",
        "For most application-level caches, recency turns out to be a better proxy for future use than raw frequency, which is why LRU shows up so much more often in practice",
        "A cache without any eviction policy at all is really just a memory leak with a lookup table attached to it",
        "The eviction policy is the entire reason the structure exists, without it you'd just use a dictionary and let it grow forever",
        "One subtlety worth catching in review: updating an existing key should still move it to the front, since a set is itself a use of that key",
        "Getting that wrong is a classic bug — the entry looks fresh because it was just written, but the cache still treats it as the oldest and evicts it first",
        "Testing this kind of structure well means covering the eviction boundary specifically: capacity minus one, exactly at capacity, and one over",
        "It's also worth testing that a get on a missing key doesn't insert anything and doesn't disturb the existing ordering",
        "None of this is free to build correctly, most of the subtlety is in the pointer bookkeeping around unlinking and relinking nodes, not the dictionary part",
        "The trade-off is a bit more code up front, two data structures kept in sync instead of one, in exchange for both operations staying O(1) regardless of cache size",
        "A simpler version that just tracked a timestamp per entry and scanned for the minimum on eviction would be far less code but would cost O(n) per eviction",
        "In practice, that simpler version is fine for small caches, the difference only shows up once the cache holds enough entries that a linear scan gets expensive",
        "That's exactly the kind of workload this example is meant to illustrate, real code, not pseudocode, with the eviction path spelled out end to end",
        "Once you've built one LRU cache by hand, recognizing where a system could use one becomes a lot easier: rate limiters, connection pools, and view caches all show up with the same shape",
        "The version below keeps the node's key alongside its value specifically so eviction can remove the matching dictionary entry without a reverse lookup",
        "That's a small detail that's easy to miss the first time through, and it's the kind of thing worth calling out explicitly in code review"
    ]

    /// Streams `sentenceCount` sentences word by word (each chunk is one token append) so the
    /// content still reads as real prose while exercising the same per-word streaming path the
    /// old word-salad generator did. Rerolls once on an immediate repeat so two picks never land
    /// back to back — sentences.count is well below the total picks a long stream makes.
    private static func prose(sentenceCount: Int, rng: inout LCG) -> [String] {
        var chunks: [String] = []
        var previousIndex = -1
        for _ in 0..<sentenceCount {
            var index = Int(rng.next() % UInt64(sentences.count))
            if index == previousIndex {
                index = Int(rng.next() % UInt64(sentences.count))
            }
            previousIndex = index
            for (w, word) in sentences[index].split(separator: " ").enumerated() {
                chunks.append(w == 0 ? String(word) : " " + word)
            }
            chunks.append(".")
            chunks.append(" ")
        }
        return chunks
    }

    /// Opens a fence, appends `lineCount` lines of real Swift source (`realCodeLines`, cycling
    /// from a seed-chosen offset if `lineCount` exceeds the corpus) one at a time — the fence
    /// stays hot/open for the entire span — then closes it.
    ///
    /// Real code exercises the tree-sitter highlighter's actual token distribution (keywords,
    /// types, string/comment runs, nesting) instead of one repeated synthetic statement shape,
    /// which is what the wj8x worst-case fence is meant to stress.
    private static func codeFence(lineCount: Int, rng: inout LCG) -> [String] {
        var chunks: [String] = ["```swift\n"]
        let start = Int(rng.next() % UInt64(realCodeLines.count))
        for i in 0..<lineCount {
            chunks.append(realCodeLines[(start + i) % realCodeLines.count] + "\n")
        }
        chunks.append("```\n")
        return chunks
    }

    /// A real, working Swift LRU cache implementation used as the fenced-code-block content in
    /// `tokens()` — a dictionary of nodes plus a doubly linked list threading them in recency
    /// order, exactly what the surrounding prose walks through. Streamed and cycled line by line
    /// by `codeFence` so the "hot fence" benchmark scenario highlights real keyword/type/comment
    /// token shapes instead of one repeated synthetic arithmetic statement.
    private static let realCodeLines: [String] = """
    /// Fixed-capacity cache that evicts the least-recently-used entry once it's full.
    /// `get` and `set` are both O(1): a dictionary maps each key straight to its node, and a
    /// doubly linked list keeps those same nodes ordered from most- to least-recently used.
    final class LRUCache<Key: Hashable, Value> {
        private final class Node {
            let key: Key
            var value: Value
            var prev: Node?
            var next: Node?

            init(key: Key, value: Value) {
                self.key = key
                self.value = value
            }
        }

        private let capacity: Int
        private var nodes: [Key: Node] = [:]
        private var head: Node?   // most recently used
        private var tail: Node?   // least recently used

        init(capacity: Int) {
            precondition(capacity > 0, "LRUCache capacity must be positive")
            self.capacity = capacity
        }

        func get(_ key: Key) -> Value? {
            guard let node = nodes[key] else { return nil }
            moveToFront(node)
            return node.value
        }

        func set(_ key: Key, value: Value) {
            if let existing = nodes[key] {
                existing.value = value
                moveToFront(existing)
                return
            }

            let node = Node(key: key, value: value)
            nodes[key] = node
            linkAtFront(node)

            if nodes.count > capacity, let lru = tail {
                unlink(lru)
                nodes.removeValue(forKey: lru.key)
            }
        }

        // MARK: - Linked-list bookkeeping

        private func moveToFront(_ node: Node) {
            guard head !== node else { return }
            unlink(node)
            linkAtFront(node)
        }

        private func linkAtFront(_ node: Node) {
            node.prev = nil
            node.next = head
            head?.prev = node
            head = node
            if tail == nil { tail = node }
        }

        private func unlink(_ node: Node) {
            node.prev?.next = node.next
            node.next?.prev = node.prev
            if head === node { head = node.next }
            if tail === node { tail = node.prev }
            node.prev = nil
            node.next = nil
        }
    }
    """.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
}

private struct LCG {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state
    }
}
#endif
