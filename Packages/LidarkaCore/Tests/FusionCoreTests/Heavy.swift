import Foundation
import Testing

extension Tag {
    /// A heavy synthetic scan: pure Swift, seconds to a minute a test. Linux runs every one
    /// (`scripts/swift-linux.sh test`); the build Mac's `test` job skips them and `test --full`
    /// runs them too (docs/dev/remote-builds.md, «Тести на Mac»).
    @Tag static var heavy: Self
}

/// Whether heavy tests run here: everywhere but where `LIDARKA_SKIP_HEAVY=1`, which
/// `scripts/ci/test.sh` sets for the simulator's tests (`TEST_RUNNER_LIDARKA_SKIP_HEAVY`).
enum Heavy {
    static var runs: Bool { ProcessInfo.processInfo.environment["LIDARKA_SKIP_HEAVY"] != "1" }
}

extension Trait where Self == ConditionTrait {
    /// Skips a heavy test or suite where heavy tests are off; pair it with `.tags(.heavy)`.
    static var heavyRuns: Self {
        .enabled(if: Heavy.runs, "heavy synthetic test: Linux and `remote-xcode.sh run test --full` run it")
    }
}
