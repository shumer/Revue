import GitHubAPI
import Testing
@testable import RevueCore

@MainActor
@Suite struct PagedStoreTests {
    private struct Failure: Error {}

    /// Answers in the order given; a nil is a failure.
    private actor Script {
        private var answers: [[String]?]
        private(set) var asked: [Int] = []

        init(_ answers: [[String]?]) {
            self.answers = answers
        }

        func next(page: Int) throws -> Page<String> {
            asked.append(page)
            guard let items = answers.removeFirst() else { throw Failure() }
            return Page(items: items, hasNext: false, pageCount: 3)
        }
    }

    private func store(_ script: Script) -> PagedStore<String, String> {
        PagedStore(query: "q") { _, page in try await script.next(page: page) }
    }

    @Test func refreshChangesTheRowsInPlaceAndKeepsThemWhenItFails() async {
        let script = Script([["a"], ["a", "b"], nil, ["c"]])
        let store = store(script)

        // Nothing was loaded yet, so there is nothing to refresh.
        await store.refresh()
        #expect(await script.asked.isEmpty)

        await store.reload()
        await store.refresh()
        #expect(store.items == ["a", "b"] && store.state.value != nil && store.pageCount == 3)

        // A failed refresh leaves the list and shows no error.
        await store.refresh()
        #expect(store.items == ["a", "b"] && store.state.error == nil)

        // The page on screen is the one that is read again.
        await store.go(toPage: 2)
        #expect(await script.asked == [1, 1, 1, 2] && store.items == ["c"])
    }

    @Test func refreshDoesNotRetryAFailure() async {
        let failing = Script([nil, ["late"]])
        let failed = store(failing)
        await failed.reload()
        await failed.refresh()
        // The person sees the failure and retries it; a timer does not hide it.
        #expect(failed.state.error != nil && failed.items.isEmpty)
        #expect(await failing.asked == [1])
    }
}
