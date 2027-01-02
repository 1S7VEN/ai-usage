import Testing
@testable import ClaudeBar

/// What Settings says about updates. The Updates page and the sidebar footer
/// print the same status, so they can never disagree.
@Suite
struct UpdateStatusTests {
    private let ready = UpdateStatus(currentVersion: "0.5.3", availableVersion: "0.5.4")
    private let upToDate = UpdateStatus(currentVersion: "0.5.3", availableVersion: nil)

    @Test func `should name the new version on the Updates page when one is ready`() {
        #expect(ready.summary == "当前版本：0.5.3。版本 0.5.4 已就绪，可安装更新。")
        #expect(ready.summary(isEnglish: true) == "Current version: 0.5.3. Version 0.5.4 is ready.")
    }

    @Test func `should say only the version you're on when no update is found`() {
        #expect(upToDate.summary == "当前版本：0.5.3。")
        #expect(upToDate.summary(isEnglish: true) == "Current version: 0.5.3.")
    }

    @Test func `should name the new version in the sidebar when one is ready`() {
        #expect(ready.footer == "v0.5.3 · 有新版本 0.5.4")
        #expect(ready.footer(isEnglish: true) == "v0.5.3 · Update 0.5.4")
    }

    @Test func `should say up to date in the sidebar when no update is found`() {
        #expect(upToDate.footer == "v0.5.3 · 已是最新")
        #expect(upToDate.footer(isEnglish: true) == "v0.5.3 · Up to date")
    }

    @Test func `should offer to install the update when one is ready`() {
        #expect(ready.actionTitle == "新版本 0.5.4 可用")
        #expect(ready.buttonTitle == "安装更新")
        #expect(ready.actionTitle(isEnglish: true) == "Version 0.5.4 available")
        #expect(ready.buttonTitle(isEnglish: true) == "Install Update")
    }

    @Test func `should offer to check for updates when no update is found`() {
        #expect(upToDate.actionTitle == "检查更新")
        #expect(upToDate.buttonTitle == "立即检查")
        #expect(upToDate.actionTitle(isEnglish: true) == "Check for Updates")
        #expect(upToDate.buttonTitle(isEnglish: true) == "Check Now")
    }

    @Test func `should compare semantic versions accurately`() {
        #expect(UpdateStatus.isNewerVersion("v1.4.0", than: "1.3.0") == true)
        #expect(UpdateStatus.isNewerVersion("1.10.0", than: "1.9.9") == true)
        #expect(UpdateStatus.isNewerVersion("v1.4.0", than: "1.4.0") == false)
        #expect(UpdateStatus.isNewerVersion("1.3.9", than: "1.4.0") == false)
    }
}
