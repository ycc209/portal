# 入口 1.2

在主視窗與選單列查看本機和已配對 Mac 的網頁。支援 macOS 26 以上的 Apple Silicon 與 Intel Mac。兩台機器使用相同 App，不需設定 SSH 或另外安裝常駐程式。

## 安裝和配對

1. 在兩台 Mac 安裝 Tailscale，確認兩台能在同一個 Tailscale 網路中看見彼此。兩台都要有 Tailscale IPv4 位址。若網路有自訂存取規則，須允許裝置間的 TCP 49273 連線。
2. 將「入口.app」拖入「應用程式」並開啟。若 Mac 詢問是否接受傳入連線，配對功能需要此權限。兩台都要保持「入口」執行中，關閉主視窗後仍會在選單列運作。
3. 在兩台的「裝置配對」核對對方的名稱和 Tailscale IP。兩分鐘內在兩邊各按一次「配對」並確認。清單會列出同一網路上的 Mac，對方也必須有執行入口才能完成配對。
4. 想分享本機網頁時，勾選「也讓對方開啟這台 Mac 的 localhost 網頁」。兩台各自決定，日後可在「裝置配對」中按裝置開關。只配對而未勾選時會分享可見的 Tailscale 網址。
5. 約每 10 秒更新遠端清單。點網頁名稱或右側數字即可開啟，⌘R 可手動更新。其他 Mac 可逐台加入。

只有信任的裝置才適合開啟 localhost 分享。對方能操作網頁提供的功能，包含沒有密碼的網站。此開關包含之後新增的可見本機頁面。若不想分享某個頁面，在來源 Mac 的「⋯」選「隱藏」。臨時、其他 App、SSH 轉送及本程式自身的轉送不列入 localhost 分享。遠端清單未提供關閉程式、改名、變更 Serve 網址等管理功能。

「取消配對」會在本機停止分享、移除清單與中斷轉送。另一台在線時會收到解除通知。若當時離線，重新配對前請在兩台各自移除舊配對。解除配對、隱藏或關閉 localhost 分享都不會撤回原有 Tailscale Serve 或 Funnel 網址的權限。

## 連線方式與限制

- 使用 Tailscale 的本機 CLI 查詢裝置。用通道介面上的 Tailscale IPv4 位址接收連線，配對時核對裝置識別碼，使用 CryptoKit 驗證雙方簽章。每組配對各自產生金鑰，儲存在目前使用者的 Application Support 下，配對檔權限為 0600。不要將這個檔案傳給其他人。
- 雙方可在已驗證的連線上收發清單和網頁連線。主機名稱、專案與標題來自配對裝置，可能含私人資訊。藍色 Tailscale 網址及橘色公開網址直接開啟，保留原有權限。程式不會自動建立任何公開網址。
- 點遠端 localhost 網頁會在此機的 127.0.0.1 建立本機轉送，優先用原連接埠。若已占用則改用可用的埠。要求固定埠、憑證或特定來源的網站、需要多個後端連接埠或多個程序共同監聽的網站，可能無法完整使用。只轉送來源 Mac 已辨識且允許的網頁。結束程式即停止轉送。
- 若一直沒有連線，請核對兩邊的系統時間、Tailscale 登入狀態、裝置 IP、網路存取規則、macOS 防火牆與版本。僅在兩台 Apple Silicon Mac 實測過，Intel 版本已編譯但未做實機驗證。
- 隨附測試版使用 Apple Development 簽章，尚未經 Developer ID 簽署與 Apple 公證。從網路取得的副本可能被 macOS 擋下。自行建置可使用下方指令。

## 建置與測試

在安裝 Xcode 及 macOS 26 或更新 SDK 的 Mac 執行下列指令。

```bash
swift test
./build.sh
```

產物在 `build/入口.app`。加上 `--install` 會備份現有程式、替換並啟動。預設產出通用二進位檔，識別碼為 `io.github.ycc209.portal`。若要延用既有設定，須沿用原本的 bundle ID。可在不加入版本控制的 `local.env` 設定 `PORTAL_BUNDLE_ID` 和 `PORTAL_SIGN_ID`。未指定簽章時使用 ad hoc 簽署。

本機指令列也可在「入口」尚未啟動時傳入 `--pair-with 裝置ID`，另一台仍需確認。加 `--share-local` 才會開放 localhost。傳入 `--forget-peer 裝置ID` 解除配對。診斷模式 `--portal-report` 在本機偏好設定暫存裝置 ID 和連接埠，下次一般啟動清除。合併 `--check-peer 裝置ID --check-port 數字` 可啟動該已授權頁面的本機轉送，供連線測試。

## 它怎麼找頁面

- **Tailscale**：每 10 秒問一次 `tailscale serve status --json`。平常只讀；只有你按了「關掉網址」或「改數字」才會改。
- **localhost**：每 5 秒用 `lsof` 看有哪些 port 開著，向每個 port 要一次首頁，會回網頁的才列出來。標題和圖示就是從首頁來的。
- 同一頁有兩種網址時，合成一列。
- 臨時的 port（49152 以上）、別的 App 自己開的、你隱藏的，都收在「其他」，也不會通知。
- localhost 的新頁面要開著 8 秒以上才會通知。
- 本機清單由這台電腦自行偵測。改過的名字和隱藏的頁面存在這台電腦的 App 設定裡。

## 畫面怎麼看

每一列右邊的小牌子是門牌，上面的數字就是那個網址的 port，按下去就用那個網址打開。

- **藍色**：Tailscale 的網址，你的手機和其他電腦也打得開。那一區標題右邊是這台電腦在 Tailscale 上的名字，後面接「:」和門牌的數字就是完整網址。
- **橘色、寫著「公開」**：網路上任何人都打得開。
- **灰色**：localhost。雙向箭頭代表配對裝置上的網頁。
- **虛線框**：現在打不開，可能是程式沒在跑，或 Tailscale 沒有連線。

## 關掉和改數字

本機頁面才有以下管理功能，執行前會先詢問。

- **關掉這個頁面**：請佔著那個 port 的程式結束，跟 `kill $(lsof -ti :port)` 一樣。四秒後還沒停，會問要不要強制關掉。別的 App 自己開的、Docker 和 OrbStack 容器的 port 不能從這裡關，因為會連整個 App 或所有容器一起關掉。
- **關掉 Tailscale 網址**：`tailscale serve --https=數字 off`（公開的用 `tailscale funnel`）。程式不會停，localhost 還是打得開。
- **改 Tailscale 網址的數字**：先在新的數字開好，再關掉舊的，所以失敗時舊的還在。公開的網址只能用 443、8443、10000。改過的名字和隱藏會跟著過去，也不會當成新頁面通知。
- localhost 的數字是那個程式自己決定的，入口改不了。要改得改那個專案自己的設定，再重開。
- 沒加 `--bg` 的 `tailscale serve` 開的網址，要停掉那個指令才會關，所以選單裡沒有這兩項。

## 程式放哪裡

- `Sources/PortalCore`：讀 Tailscale、讀 port、合成清單、判斷哪些是新的、關掉程式、組出要給 Tailscale 的指令，也處理配對與連線。測試放在 Tests。
- `Sources/Portal`：畫面、選單列、通知。
- `build.sh`：把程式包成 App。App 的識別碼預設是 `io.github.ycc209.portal`；想用自己的，在這個資料夾放一個 `local.env`，裡面寫 `PORTAL_BUNDLE_ID=你的識別碼`，git 不會上傳它。

不想動到真的設定來測試時，可以用這幾個環境變數（`PORTAL_SNAPSHOT` 只有 debug 版有）：`PORTAL_TAILSCALE`（假的 tailscale 程式）、`PORTAL_STORE`（另一份設定）、`PORTAL_SNAPSHOT`（把畫面存成圖片後結束）。

## 授權

MIT，見 [LICENSE](LICENSE)。
