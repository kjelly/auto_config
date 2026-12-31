# Neovim 手把筆記

建立 `~/notes`，或在 `~/.vim_custom.vim` 設定 `let g:notes_root = expand('~/Documents/notes')`。透過 SSH 使用時，筆記位於執行 Neovim 的主機。

在一般視窗按 **Space Space →**、**Space Space l** 或輸入 `:NotesBrowse`。首頁和 Markdown 檔案直接在目前視窗切換，不開新分頁或分割窗。只有操作選單和 fzf 選擇器會暫時浮出。

## 閱讀時切換筆記

按 **Space →** 直接開啟 fzf 檔名清單，↑↓ 選擇後按 Enter。也可在「筆記操作」選單選「瀏覽其他筆記」、「搜尋筆記全文」或「筆記首頁」。搜尋框按 Tab 切換搜尋類型。Esc 取消選取，仍停留在原文。切換檔案會保留原 Buffer 的未存變更，不自動寫檔。

鍵盤可在選單出現後按 `l`，快速連按 `Space l` 仍是原本的 LocalLeader 視窗快捷鍵。

## 開啟選單

在筆記一般模式按 Space 開啟筆記操作，連按兩次 Space 開啟手把選單。首頁單按 Space 仍可快速記錄，等候時間沿用 timeoutlen。筆記操作與手把主選單之間可單按 Space 互切，第二下較慢時也能從筆記操作切到手把選單。

直接以 `:edit`、`:Note` 或其他選擇器開啟筆記目錄內的 Markdown 時，按 Space Space 進入手把選單，再按 Space 切到筆記操作。也可以執行 `:NotesMenu` 或 `:GamepadMenu`。這些入口不會重新開檔或覆蓋未儲存文字。若正在輸入，請先按一次 Esc 回一般模式。

## 進入、返回和退出

| 位置 | 操作 |
| --- | --- |
| 首頁 | ↑↓ 或 j/k 選擇，Enter 開啟。→ 或 l 搜尋檔名，Tab 搜尋全文，Space 快速記錄 |
| 閱讀 | ↑↓ 或 j/k 沿顯示行移動，←→ 或 h/l 翻半頁，Tab 開啟章節大綱，Space 開啟操作選單 |
| 已有筆記 | Enter 在游標前輸入。Space、Enter 儲存，也可用原生 `:w` |
| 輸入中 | Esc 結束輸入並回到一般模式。方向鍵移動游標，Backspace 刪字 |
| 筆記一般模式 | Backspace 返回首頁、來源清單或搜尋。若有變更，可繼續編輯、儲存後返回或保留在 Buffer |
| 筆記一般模式 | Esc 退出筆記操作，仍停留在目前檔案。未存變更保持原樣，不跳回之前的開發檔案或位置 |
| 首頁 | Esc、Backspace 或 h 離開至同一視窗的空白 Buffer |
| 操作選單 | Enter 執行，Esc、Backspace 或 h 取消 |

原有 Leader 逗號、LocalLeader 空格與 Space Space 選單保留。一般可編輯檔案按 Space Space Enter 即可輸入，Space Space ↓ Enter 開始逐字選取。筆記中可用 `:NotesKeys` 暫時切換原生鍵位，再執行一次恢復。切到其他視窗時解除手把映射，包括另一個視窗開著相同檔案的情形。

## 記錄與修改

- **快速記錄**。首頁 Enter 直接進入有檔名的 Markdown Buffer。以鍵盤或裝置語音輸入法輸入，Esc 檢查，Enter 儲存並返回。預設寫入 inbox/，檔名使用時間和防重複尾碼。閱讀時也可從 Space 選單選擇在同一目錄新增。
- **補充段落**。按 Space 選擇「在下方新增段落」或「行尾輸入」。Esc 結束輸入，原生 u 復原、Ctrl-R 重做；手把選單也有同樣操作。
- **更正辨識文字**。先在 Insert 模式用方向鍵定位，Esc 回到一般模式，Space 選「選取文字」。用方向鍵選取，再按 Space、Enter 執行原生 c，輸入正確文字。選取選單也提供複製、刪除和另存新筆記。
- **未儲存筆記**。首頁可列出仍在 Neovim 的修改中 Markdown Buffer，包括還沒寫入磁碟的快速記錄。離開前請儲存重要內容。

## 搜尋與資料

- 需要 fzf-lua、fzf 和 ripgrep。全文按磁碟內容做不分大小寫的字面搜尋。Tab 切換全文、檔名和已存在檔案的未存內容。Enter 直接開啟檔案；從命中行按 Backspace 會帶著查詢重新搜尋。搜尋框內 Backspace 刪字，Esc 關閉搜尋。保留既有 Alt+U。
- 章節大綱辨識 # 至 ###### 標題並略過圍欄程式碼。大綱、最近閱讀、釘選及收件匣都用 fzf 選取。
- 讀寫、Undo、Swap、檔案格式、外部變更警告與儲存掛鉤沿用 Neovim 的原生行為。檔案是本機 Markdown，未提供同步、加密或隱私隔離。
- 釘選、最近 20 篇路徑與筆記閱讀位置儲存在 stdpath('state')。設定 `let g:notes_persist = v:false` 可停用這部分讀寫，不會清除已有紀錄。

## 驗證

從 repo 根目錄執行。筆記測試用合成檔案與實際按鍵，替換 fzf 選擇器來驗證選取回呼。

```sh
nvim --clean --headless -l roles/vim/files/tests/notes.lua
nvim --clean --headless -l roles/vim/files/tests/gamepad.lua
```
