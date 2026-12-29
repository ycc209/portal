# 入口

Mac 程式。把這台電腦上所有的頁面列在一起，Tailscale 和 localhost 都有，點一下就打開。有新頁面會跳通知。

```bash
./build.sh --install
```

會做出 `入口.app`，放進「應用程式」並打開。測試：`swift test`。需要 macOS 26 和 Swift 6（裝了 Xcode 就有）。

## 它怎麼找頁面

- **Tailscale**：每 10 秒問一次 `tailscale serve status --json`。平常只讀；只有你按了「關掉網址」或「改數字」才會改。
- **localhost**：每 5 秒用 `lsof` 看有哪些 port 開著，向每個 port 要一次首頁，會回網頁的才列出來。標題和圖示就是從首頁來的。
- 同一頁有兩種網址時，合成一列。
- 臨時的 port（49152 以上）、別的 App 自己開的、你隱藏的，都收在「其他」，也不會通知。
- localhost 的新頁面要開著 8 秒以上才會通知。
- 除了這台電腦和本機的 Tailscale 程式，不連到任何地方。改過的名字和隱藏的頁面存在這台電腦的 App 設定裡。

## 畫面怎麼看

每一列右邊的小牌子是門牌，上面的數字就是那個網址的 port，按下去就用那個網址打開。

- **藍色**：Tailscale 的網址，你的手機和其他電腦也打得開。那一區標題右邊是這台電腦在 Tailscale 上的名字，後面接「:」和門牌的數字就是完整網址。
- **橘色、寫著「公開」**：網路上任何人都打得開。
- **灰色**：localhost，只有這台電腦打得開。
- **虛線框**：現在打不開，可能是程式沒在跑，或 Tailscale 沒有連線。

## 關掉和改數字

每一列的「⋯」或按右鍵，都會先問一次才做：

- **關掉這個頁面**：請佔著那個 port 的程式結束，跟 `kill $(lsof -ti :port)` 一樣。四秒後還沒停，會問要不要強制關掉。別的 App 自己開的、Docker 和 OrbStack 容器的 port 不能從這裡關，因為會連整個 App 或所有容器一起關掉。
- **關掉 Tailscale 網址**：`tailscale serve --https=數字 off`（公開的用 `tailscale funnel`）。程式不會停，localhost 還是打得開。
- **改 Tailscale 網址的數字**：先在新的數字開好，再關掉舊的，所以失敗時舊的還在。公開的網址只能用 443、8443、10000。改過的名字和隱藏會跟著過去，也不會當成新頁面通知。
- localhost 的數字是那個程式自己決定的，入口改不了。要改得改那個專案自己的設定，再重開。
- 沒加 `--bg` 的 `tailscale serve` 開的網址，要停掉那個指令才會關，所以選單裡沒有這兩項。

## 程式放哪裡

- `Sources/PortalCore`：讀 Tailscale、讀 port、合成清單、判斷哪些是新的、關掉程式、組出要給 Tailscale 的指令。測試都在這裡。
- `Sources/Portal`：畫面、選單列、通知。
- `build.sh`：把程式包成 App。App 的識別碼預設是 `io.github.ycc209.portal`；想用自己的，在這個資料夾放一個 `local.env`，裡面寫 `PORTAL_BUNDLE_ID=你的識別碼`，git 不會上傳它。

不想動到真的設定來測試時，可以用這幾個環境變數（`PORTAL_SNAPSHOT` 只有 debug 版有）：`PORTAL_TAILSCALE`（假的 tailscale 程式）、`PORTAL_STORE`（另一份設定）、`PORTAL_SNAPSHOT`（把畫面存成圖片後結束）。

## 授權

MIT，見 [LICENSE](LICENSE)。
