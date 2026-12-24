# Changelog

## 1.2.9 (build 12) — 2026-12-25

### Folder recovery

- Apps that return in stages during an update can rejoin the same folder in their original order. Each missing app keeps its own ten-minute window while OpenLaunchPad is running.
- Resetting the layout clears old folder history, even if the grid already matches the default layout.
- If saving a restored folder fails, the next scan can retry without losing its name or order.

### 繁體中文

- 更新期間暫時消失的 App 即使分批回來，也能依原順序回到原資料夾。OpenLaunchPad 持續執行時，每個 App 各有 10 分鐘的保留時間。
- 重置排列後，即使畫面原本就與預設排列相同，舊資料夾也不會再次出現。
- 如果還原資料夾時儲存失敗，下次掃描仍可重試，保留原本的名稱和順序。

## 1.2.8 (build 11) — 2026-12-25

### App discovery

- Fixed a scan issue that could hide apps in a subfolder when a hidden file or link appeared just before it. The same three Applications folders are scanned.
- OpenLaunchPad now appears in the grid and search results. Select its icon to close the launcher, including from inside a folder. The background agent stays hidden.

### 繁體中文

- 修正掃描隱藏檔案或連結時，可能漏掉下一個子資料夾內應用程式的問題。掃描範圍維持原本的三個應用程式目錄。
- OpenLaunchPad 現在會出現在網格和搜尋結果中。在網格、搜尋結果或資料夾中點選它的圖示，即可收起啟動台。背景程式仍保持隱藏。

## 1.2.7 (build 10) — 2026-12-23

### Installation

- OpenLaunchPad and its disk image are now signed with Developer ID and
  notarized by Apple. With the default Gatekeeper settings, you can open
  the app without changing Privacy & Security.
- Both files include a notarization ticket for offline verification. The
  launcher, background agent and Sparkle helpers use the Hardened Runtime.
- To update, choose **Check for Updates** in the search field menu or
  download the new disk image and replace the app in Applications.
  Your saved layout stays on your Mac.

### 繁體中文

- OpenLaunchPad 與磁碟映像檔都已使用 Developer ID 簽署並通過 Apple 公證。在 Gatekeeper 的預設設定下，首次開啟無須更改「隱私權與安全性」。
- App 和磁碟映像檔都附有公證票證，方便 macOS 離線驗證。啟動器、背景程式和 Sparkle 更新工具均已啟用 Hardened Runtime。
- 可從搜尋欄選單選擇 **Check for Updates**，或下載新版本並替換「應用程式」裡的舊版。原有排列會保留在 Mac 上。

## 1.2.6 (build 9) — 2026-12-03

### Fixed

- Arrow keys: the first press now selects the first app on the page instead of
  skipping it, and pressing Left on a later page no longer jumps back a page.
- Up and Down follow the rows you see. On a page that is not full, Down no
  longer jumps to another page in a different column; it stops at the last app
  in a short row. Crossing to the next or previous page keeps the column and
  skips empty pages.
- At the top row of the first page or the bottom row of the last page, Up and
  Down leave the selection where it is. This also applies inside folders.
- An empty page or an empty search clears the selection instead of keeping a
  stale one. Saved pages are never changed by keyboard navigation.

### Validation

- All 234 deterministic core tests passed, including 10 new navigation cases.
- All 23 runtime checks passed, including the new offscreen keyboard
  navigation check at three widths, 1×/2× scales, and LTR/RTL.
- SwiftFormat, strict SwiftLint, and the website's ESLint checks passed.
- Apple silicon Release build and deep signature verification passed.

### 繁體中文

- 方向鍵：第一次按會選中這一頁的第一個 App，不再跳過；在第二頁以後按左鍵也不會跳回上一頁。
- 上下鍵照畫面上的行移動。頁面沒排滿時，往下不會跳到別頁的另一欄，而是停在較短那一列的最後一個 App；跨頁時保留同一欄，並跳過空白頁。
- 在第一頁最上排按上鍵、或最後一頁最下排按下鍵時，選取停在原地；資料夾內也一樣。
- 空白頁或沒有搜尋結果時會清除選取。用鍵盤移動不會改動存好的頁面。

## 1.2.5 (build 8) — 2026-12-02

The app behaves as in 1.2.4. This release tidies the code and documentation.

### Changed

- Formatted all Swift code with the repository's SwiftFormat and SwiftLint
  settings, based on the Airbnb Swift Style Guide. Long functions and files were
  split into focused helpers without changing behavior.
- Added the website source with Airbnb JavaScript lint settings. Hosting notes
  stay local.
- Consolidated development documentation, source navigation, and runtime check
  coverage into linked indexes.
- Replaced repeated AppKit compilation instructions with one shared recipe and
  documented temporary-fixture cleanup.
- Removed the one-off README capture fixture; moved the read-only memory sampler
  to `scripts/sample-agent-memory.zsh`. Core and runtime regression checks remain.

### Validation

- All 224 deterministic core tests passed.
- All 22 runtime checks passed, including the on-screen drag, folder, menu bar,
  multi-display accessibility, reset, search, and update checks.
- SwiftFormat, strict SwiftLint, and the website's ESLint checks passed.
- Apple silicon Release build and deep signature verification passed.

### 繁體中文

- App 的行為與 1.2.4 相同，這一版整理程式碼與文件。
- Swift 程式碼依 Airbnb Swift 風格與專案設定統一格式；過長的函式與檔案拆成小的輔助函式，行為不變。
- 加入網站原始碼與 Airbnb JavaScript lint 設定；主機相關紀錄只保留在本機。

## 1.2.4 (build 7) — 2026-11-26

### Changed

- When a folder has only one app left because the other was deleted or is being
  updated, the app now replaces the folder at once instead of after ten minutes.
  If the other app returns within ten minutes, the folder comes back in place
  with its name and order.

### Validation

- All 224 deterministic core tests passed, including the new folder cases.
- All 19 runtime checks passed, including reset, drag, folder, catalog refresh,
  and update checks.
- Apple silicon Release build and deep signature verification passed.

### 繁體中文

- 資料夾因 App 被刪除或正在更新而只剩一個 App 時，會立刻變回單一 App，不再等十分鐘。
  若另一個 App 在十分鐘內回來，資料夾會以原本的名稱與順序回到原位。

## 1.2.3 (build 6) — 2026-11-26

The app behaves as in 1.2.2. This release corrects a test.

### Fixed

- The reset check no longer fails when OpenLaunchPad is installed. It now uses the
  launcher's own list of apps. **Reset Launchpad** itself was correct.

### Validation

- All 219 deterministic core tests passed.
- The reset check passed, and it detects three deliberately broken resets.
- Apple silicon Release build and deep signature verification passed.

### 繁體中文

- App 的行為與 1.2.2 相同，這一版只修正測試。
- 已安裝 OpenLaunchPad 時，重設檢查不會再誤報失敗。**Reset Launchpad** 功能本身一直正常。

## 1.2.2 (build 5) — 2026-11-25

### Fixed

- An app that disappears while it is updated or reinstalled keeps its position
  and folder for ten minutes instead of moving to the end of the last page.
- A change in the application folders during a drag no longer makes that drag and
  every later one fail. After a save conflict, the next drag works again.
- A catalog refresh no longer closes an open folder. Changes wait until the folder
  closes or the drag ends, and a refresh that finds nothing new changes nothing.
- An updated app shows its new name and icon without restarting the agent. Icons of
  newly installed first-page apps are loaded before the next opening.
- Apps added to or removed from subfolders are noticed, and so is a `~/Applications`
  folder created later.

### Validation

- All 219 deterministic core tests passed.
- The new catalog refresh check passed, and the existing drag, folder, paging, icon,
  search, and update checks still pass.
- Apple silicon Release build and deep signature verification passed.

### 繁體中文

- App 更新或重新安裝時，位置與資料夾會保留十分鐘，不會再排到最後一頁。
- 拖曳途中 App 清單變動，不會再讓這次與之後的拖曳失敗。
- 清單更新不會再關閉開啟中的資料夾；沒有變動時不會重新整理畫面。
- App 更新後會顯示新名稱與新圖示，不需重新啟動背景程式。
- 會偵測子資料夾的變動，也會偵測之後才建立的 `~/Applications`。

## 1.2.1 (build 4) — 2026-11-25

### Fixed

- After replacing the app by hand, the old background agent kept running until
  the next login, so new features such as **Check for Updates** stayed hidden.
  Opening OpenLaunchPad now ends an outdated agent and starts the new one.

### Validation

- All 207 deterministic core tests passed, including the agent identity cases.
- Isolated launcher runs passed for an agent whose app was moved to the Trash,
  overwritten in place, or deleted, for an unchanged copy, and for an agent that
  refuses to quit.
- Apple silicon Release build and deep signature verification passed.

### 繁體中文

- 手動取代 App 後，舊的背景程式會一直執行到下次登入，因此看不到 **Check for Updates**
  等新功能。現在開啟 OpenLaunchPad 時，會先結束過期的背景程式，再啟動新版。

## 1.2 (build 3) — 2026-11-25

### Added

- **Check for Updates** in the search field's menu. It closes the launcher, then
  downloads, verifies, and installs a newer release with Sparkle. Nothing is
  contacted until the command is chosen.
- Copies of 1.1 and earlier have no updater. Install 1.2 by hand once.

### Validation

- 201 deterministic core tests passed, including the update cases.
- A test build updated itself with Sparkle: download, signature check,
  installation, and relaunch of the embedded agent.
- Apple silicon Release build and deep signature verification passed.

### 繁體中文

- 搜尋欄選單新增 **Check for Updates**：收起啟動器後，以 Sparkle 下載、驗證並安裝新版本。
  只有點選時才會連線。
- 1.1 及更早的版本沒有更新功能，需要先手動安裝一次 1.2。

## 1.1 (build 2) — 2026-11-12

### Fixed

- Safari now appears in the launcher and search when macOS exposes it through
  a hidden symbolic link in `/Applications`. Discovery accepts hidden app links
  to visible application directories while continuing to skip ordinary hidden
  apps, hidden directories, broken links, and links to hidden targets.
- Existing layouts are preserved. Restart OpenLaunchPad after updating so the
  application catalog refreshes; resetting the layout is unnecessary.
- Application symbolic links are resolved to their actual bundle paths before
  loading icons and launching, so Safari appears without a shortcut arrow.

### Validation

- 195 deterministic core tests passed, including the discovery regression case.
- Production discovery found the installed Safari at `/Applications/Safari.app`.
- Apple silicon Release build and deep signature verification passed.

### 繁體中文

- 修正 Safari 未出現在啟動器與搜尋中的問題：macOS 可能以帶有隱藏屬性的
  `/Applications/Safari.app` 符號連結提供 Safari，舊版掃描器會略過該連結。
- 更新後重新啟動 OpenLaunchPad 即可重新掃描，不需要重置既有排列。
- 讀取圖示及啟動前先解析符號連結的實際 App 路徑，移除 Safari 圖示的捷徑箭頭。
- 一般隱藏應用程式、隱藏目錄、失效連結與指向隱藏目標的連結仍會被過濾。
