# 手把瀏覽本機筆記

在一般模式依序按 Space、Space、→，或執行 `:NotesBrowse`。預設使用現有的 `~/notes`。若筆記在其他地方，於 `~/.vim_custom.vim` 加入 `let g:notes_root = expand('~/Documents/notes')`。SSH 連線時使用 Neovim 所在主機的目錄。

| 按鍵 | 資料夾與釘選清單 | 閱讀預覽 |
| --- | --- | --- |
| ↑ ↓ | 上下移動 | 沿折行移動 |
| ← → | 向前／後半頁 | 向前／後半頁 |
| Enter | 進入資料夾或預覽 | 在原視窗開檔，回到一般模式 |
| Space | 釘選或取消釘選檔案 | 釘選或取消釘選目前筆記 |
| Tab | 切換目錄與釘選區 | 直接切到另一份清單 |
| Backspace | 釘選回目錄、目錄回上層、根目錄退出 | 回到原清單 |
| Esc | 退出 | 退出 |

清單只列出當層非隱藏資料夾和 .md 檔，略過符號連結。空資料夾可直接返回。釘選、清單和閱讀位置僅在本次 Neovim 工作階段保留。預覽顯示開啟當下的純文字快照，優先採用已載入的內容。磁碟檔超過 4 MiB 請直接開檔。

預覽使用不可修改的暫存區，不執行筆記中的 modeline。進入編輯後恢復原有按鍵、儲存和歷史設定。此功能不提供加密、同步或隱私隔離。手把負責瀏覽和選檔，文字輸入仍使用鍵盤或輸入法。

從 repo 根目錄執行整合測試

```sh
nvim --clean --headless -l roles/vim/files/tests/notes.lua
nvim --clean --headless -l roles/vim/files/tests/gamepad.lua
```
