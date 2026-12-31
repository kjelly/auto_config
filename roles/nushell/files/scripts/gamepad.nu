source history-query.nu
# Keep file names, storage keys and tmux ownership markers stable across renames.
const GAMEPAD_EDIT_WORKER = path self gamepad-edit.nu

# 開啟命令選單，供鍵盤與手把使用；選取後檢查命令，再按 Enter 執行。
def --env menu [] {
  menu run main
}

# 互動搜尋歷史指令，預設只搜尋目前目錄。
def --env "menu history" [
  --global # 搜尋所有目錄的歷史紀錄。
] {
  menu run (if $global { 'history_all' } else { 'history_here' })
}

# Controller workflow for Nushell 0.116+: Esc -> menu -> choose -> review -> Enter.
# Favorites live beside config.nu. Override GAMEPAD_FAVORITES_FILE for another file.
# Prefer fzf; input list supplies explicit navigation options when it is absent.
# Selecting a command only stages it for review.
$env.GAMEPAD_FAVORITES_FILE = ($env.GAMEPAD_FAVORITES_FILE? | default (
  $nu.default-config-dir | path join 'gamepad-favorites.nuon'
))
$env.GAMEPAD_UNDO = ($env.GAMEPAD_UNDO? | default [])

def "menu favorites" [] {
  if not ($env.GAMEPAD_FAVORITES_FILE | path exists) { return [] }
  let favorites = (open $env.GAMEPAD_FAVORITES_FILE)
  if ($favorites | describe) !~ '^list|^table' {
    error make {msg: '選單收藏必須是含 label、command 的列表。'}
  }
  $favorites | each {|entry|
    if (($entry.label? | describe) != string) or (($entry.command? | describe) != string) {
      error make {msg: '每筆選單收藏都需要字串 label 與 command。'}
    }
    let parameters = ($entry.parameters? | default [])
    if ($parameters | describe) !~ '^list|^table' {
      error make {msg: '收藏 parameters 必須是欄位列表。'}
    }
    if ($parameters | is-empty) { $entry | select label command } else {
      $entry | select label command parameters
    }
  }
}

def "menu has-fzf" [] { which fzf | is-not-empty }

# Keep events separate from labels, including labels that duplicate controls.
# input list cannot expose key events or restore/return the search query.
def "menu native-pick" [items: list<record>, title: string, --fuzzy, --browse, --history-controls, --path-controls, --file-controls] {
  let rows = ($items | enumerate | each {|row|
    let result = {key: enter, item: $row.item, index: $row.index, query: ''}
    let entry = {label: $row.item.label, result: $result}
    if ($row.item.variants? | default [] | length) > 1 {
      [$entry {label: $"其他參數：($row.item.group)", result: ($result | update key right)}]
    } else if $path_controls and ($row.item.kind? == directory) {
      [$entry {label: $"($row.item.label)（勾選／取消勾選）", result: ($result | update key toggle)}]
    } else { [$entry] }
  } | flatten | append [
    {label: (if $browse { '← 返回上一層' } else { '← 返回' }), result: {key: back}}
  ] | append (if $history_controls { [
    {label: '切換範圍：目前目錄', result: {key: left, query: ''}}
    {label: '切換範圍：全域', result: {key: right, query: ''}}
    {label: '切換狀態：全部／成功／失敗', result: {key: tab, query: ''}}
  ] } else { [] }) | append (if $history_controls and $fuzzy {
    [{label: '依程式篩選', result: {key: programs, query: ''}}]
  } else { [] }) | append (if $file_controls { [
    {label: '切換搜尋模式：目錄瀏覽／專案搜尋', result: {key: tab, query: ''}}
  ] } else { [] }))
  let labels = ($rows | get label | each {|label|
    $label | ansi strip | str replace --all --regex '[\x00-\x1f\x7f]' ' '
  })
  let hint = '↑↓ 選擇 · Enter 確認 · Esc 關閉' + (if $fuzzy {
    $"(char newline)輸入文字搜尋 · 清空搜尋後可選返回／切換 · 切換後需重新搜尋"
  } else { '' })
  let index = ($labels | input list --index --fuzzy=$fuzzy $"($title)(char newline)($hint)")
  if $index == null { return {key: cancel} }
  $rows | get $index | get result
}

# Home reserves letters for fixed actions. Full lists use 1..9, 0, a..z.
# Only these non-search menus opt in. Labels and user data never become bindings.
def "menu shortcuts" [items: list<record>, mode: string] {
  let keys = (match $mode {
    list => '1234567890abcdefghijklmnopqrstuvwxyz'
    home => '1234567890r'
    _ => ''
  } | split chars)
  if $mode == tools { return ($items | each {|item| $item.shortcut? | default '' }) }
  $items | take 36 | enumerate | each {|row|
    if $mode == list { $keys | get $row.index } else {
      $row.item.shortcut? | default ($keys | get -o $row.index | default '')
    }
  }
}

# Select by original index so display sanitization never changes stored values.
# fzf's backward-eof distinguishes deletion from Back and retains search text.
def "menu pick" [items: list<record>, title: string, --browse, --fuzzy, --history-controls, --path-controls, --file-controls, --query: string = '', --editor-state: path, --variants, --shortcuts: string = ''] {
  if not (menu has-fzf) {
    return (menu native-pick $items $title --browse=$browse --fuzzy=$fuzzy --history-controls=$history_controls --path-controls=$path_controls --file-controls=$file_controls)
  }
  if ($items | is-empty) and (not $fuzzy) and (not $history_controls) and (not $file_controls) { return {key: back} }
  let keys = if $shortcuts == '' or $fuzzy { [] } else { menu shortcuts $items $shortcuts }
  let direct = ($keys | enumerate | where item =~ '^[0-9a-z]$' | each {|entry|
    $"($entry.item):print\(pick-($entry.index)\)+accept"
  } | str join ',')
  let hints = ($keys | each {|key| if $key == '' { '' } else { $"[($key)] " } })
  let rows = ($items | enumerate | each {|row|
    let hint = if $row.index < ($hints | length) { $hints | get $row.index } else { '' }
    let label = ($row.item.label | ansi strip | str replace --all --regex '[\x00-\x1f\x7f]' ' ')
    $"($row.index)(char tab)($hint)($label)"
  } | str join (char newline))
  # print(key)+accept returns the event even with no matches (exit status 1).
  # Do not use --expect=backspace: it would intercept the key before deletion.
  let navigation = (if $history_controls {
    'left:print(left)+accept,right:print(right)+accept,tab:print(tab)+accept'
  } else if $browse {
    'tab:down,space:print(enter)+accept,left:print(left)+accept,right:print(right)+accept'
  } else if $fuzzy {
    'tab:down'
  } else {
    # One thumb drives a plain menu: right goes in, left goes back.
    'tab:down,space:print(enter)+accept,left:print(backspace)+accept,right:print(enter)+accept'
  })
  let back = (if $fuzzy {
    'backspace:backward-delete-char,backward-eof:print(backspace)+accept'
  } else { 'backspace:print(backspace)+accept' })
  # Search menus keep Home/End editing the query, even when it is empty.
  # Plain menus have no input field, so Home/End navigate the result list.
  let endpoints = (if $fuzzy {
    'home:beginning-of-line,end:end-of-line'
  } else { 'home:first,end:last' })
  let bindings = ([
    'enter:print(enter)+accept,shift-tab:up,page-up:page-up,page-down:page-down'
    $navigation $back $endpoints $direct
    (if $history_controls and $fuzzy { 'ctrl-p:print(programs)+accept' } else { '' })
    (if $variants { 'right:print(right)+accept' } else { '' })
    (if $file_controls { 'tab:print(tab)+accept' } else { '' })
    (if $path_controls { 'space:print(toggle)+accept' } else { '' })
    (if $editor_state != null {
      # Keep one fzf process alive. Commands contain only fixed shell syntax;
      # paths travel via environment variables and {1} is the numeric row index.
      let apply = '"$GAMEPAD_EDIT_NU" -n --no-history "$GAMEPAD_EDIT_WORKER" apply "$GAMEPAD_EDIT_STATE" {1}'
      let header = '"$GAMEPAD_EDIT_NU" -n --no-history "$GAMEPAD_EDIT_WORKER" header "$GAMEPAD_EDIT_STATE"'
      let control = 'if [ -e "$GAMEPAD_EDIT_STATE.close" ]; then printf %s "print(enter)+accept"; else printf %s ignore; fi'
      let operation = $"transform-header\(($apply)\)+transform~($control)~"
      $"enter:($operation),space:($operation),right:($operation),resize:transform-header\(($header)\)"
    } else { '' })
  ] | where {|binding| $binding != '' } | str join ',')
  let search_options = (if $fuzzy {
    ['--scheme=history' '--query' $query]
  } else { ['--no-input' '--disabled' '--no-sort'] })
  let height = if $variants and (try { (term size).rows >= 40 } catch { false }) { '~26' } else { '~16' }
  let editor_options = (if $editor_state != null { ['--with-shell' 'sh -c'] } else { [] })
  let result = (with-env {FZF_DEFAULT_OPTS: '', FZF_DEFAULT_OPTS_FILE: '', GAMEPAD_EDIT_NU: $nu.current-exe, GAMEPAD_EDIT_WORKER: $GAMEPAD_EDIT_WORKER, GAMEPAD_EDIT_STATE: ($editor_state | default '')} {
    $rows | (^fzf ...$search_options ...$editor_options --layout=reverse --height $height --cycle
      --delimiter "\t" --with-nth=2.. --bind $bindings --print-query
      --header $title) | complete
  })
  let output = ($result.stdout | lines)
  let key = ($output | get -o 1 | default '')
  if $key == backspace { return {key: back} }
  # fzf exits with status 1 when scope changes with no matches. Keep the query
  # and honor the key even when there is no selected row (or no local history).
  if $history_controls and ($key in [left right tab programs]) {
    return {key: $key, query: ($output | get 0)}
  }
  # Mode switches must work with an empty project or a query with no matches.
  # Return before decoding a selected row, which may not exist in either case.
  if $file_controls and ($key == tab) {
    return {key: tab, query: ($output | get 0)}
  }
  if $result.exit_code in [1 130] { return {key: cancel} }
  if $result.exit_code != 0 { error make {msg: $"fzf: ($result.stderr | str trim)"} }
  # A shortcut selects its own original row, independent of the highlighted row.
  if $key =~ '^pick-[0-9]+$' {
    let index = ($key | str substring 5.. | into int)
    return {key: enter, item: ($items | get $index), index: $index}
  }
  let index = ($output | get 2 | split row (char tab) | get 0 | into int)
  let selected = {key: $key, item: ($items | get $index), index: $index}
  if $file_controls { $selected | insert query ($output | get 0) } else { $selected }
}

def --env "menu remember" [] {
  $env.GAMEPAD_UNDO = ($env.GAMEPAD_UNDO | append {
    buffer: (commandline), cursor: (commandline get-cursor)
  } | last 20)
}

def --env "menu replace" [text: string] {
  menu remember
  commandline edit --replace $text
  commandline set-cursor --end
}

def --env "menu insert" [text: string] {
  menu remember
  commandline edit --insert $text
}

# Nushell cursor positions count grapheme clusters (visible characters), not
# Unicode code points or UTF-8 bytes. Keep combined accents and emoji intact.
# Line operations respect explicit newlines rather than terminal wrapping.
def "menu line-edit" [buffer: string, cursor: int, action: string] {
  let characters = ($buffer | split chars --grapheme-clusters)
  let left = ($characters | take $cursor | str join '')
  let right = ($characters | skip $cursor | str join '')
  match $action {
    line_start => {
      let offset = ($left | split row (char newline) | last | split chars --grapheme-clusters | length)
      {buffer: $buffer, cursor: ($cursor - $offset)}
    }
    line_end => {
      let offset = ($right | split row (char newline) | first | split chars --grapheme-clusters | length)
      {buffer: $buffer, cursor: ($cursor + $offset)}
    }
    previous_char => {
      let offset = ($left | split chars --grapheme-clusters | last | default '' | str length --grapheme-clusters)
      {buffer: $buffer, cursor: ($cursor - $offset)}
    }
    next_char => {
      let offset = ($right | split chars --grapheme-clusters | first | default '' | str length --grapheme-clusters)
      {buffer: $buffer, cursor: ($cursor + $offset)}
    }
    previous_word => {
      let remaining = ($left | str replace --regex '\S+\s*$|\s+$' '')
      {buffer: $buffer, cursor: ($remaining | str length --grapheme-clusters)}
    }
    next_word => {
      let remaining = ($right | str replace --regex '^\s*\S+|^\s+' '')
      {buffer: $buffer, cursor: (($buffer | str length --grapheme-clusters) - ($remaining | str length --grapheme-clusters))}
    }
    delete_previous_char => {
      let count = ($left | split chars --grapheme-clusters | drop 1 | str join '' | str length --grapheme-clusters)
      let remaining = ($characters | take $count | str join '')
      {buffer: ($remaining + $right), cursor: $count}
    }
    delete_next_char => {
      let remaining = ($right | split chars --grapheme-clusters | skip 1 | str join '')
      {buffer: ($left + $remaining), cursor: $cursor}
    }
    delete_next_word => {
      let remaining = ($right | str replace --regex '^\s*\S+|^\s+' '')
      {buffer: ($left + $remaining), cursor: $cursor}
    }
    delete_word => {
      # Whitespace-delimited words keep flags and paths together. Also remove
      # trailing whitespace, matching the usual shell "delete previous word".
      let remaining = ($left | str replace --regex '\S+\s*$|\s+$' '')
      {buffer: ($remaining + $right), cursor: ($remaining | split chars --grapheme-clusters | length)}
    }
    _ => { error make {msg: $"Unknown command-line edit: ($action)"} }
  }
}

def --env "menu edit-line" [action: string] {
  let original = {buffer: (commandline), cursor: (commandline get-cursor)}
  let edited = (menu line-edit $original.buffer $original.cursor $action)
  if $edited != $original {
    menu remember
    if $edited.buffer != $original.buffer { commandline edit --replace $edited.buffer }
    commandline set-cursor $edited.cursor
  }
}

def "menu edit-actions" [] {
  [line_start line_end delete_word previous_char next_char previous_word next_word
   delete_next_word delete_previous_char delete_next_char]
}

# Show a bounded window around the cursor. Preview text is never evaluated;
# stripping terminal controls prevents history text from changing the display.
def "menu edit-preview" [buffer: string, cursor: int, columns: int] {
  let characters = ($buffer | split chars --grapheme-clusters)
  let clean = {|text| $text | ansi strip | str replace --all (char newline) '↵' | str replace --all --regex '[\x00-\x1f\x7f]' ' ' }
  let left = (do $clean ($characters | take $cursor | str join '') | split chars --grapheme-clusters)
  let right = (do $clean ($characters | skip $cursor | str join '') | split chars --grapheme-clusters)
  let budget = ([4 ((($columns - 12) / 2) | math floor | into int)] | math max)
  let right_count = ([($right | length) ($budget // 2)] | math min)
  let left_count = ([($left | length) ($budget - $right_count)] | math min)
  let right_count = ([($right | length) ($budget - $left_count)] | math min)
  let before = ($left | last $left_count | str join '')
  let after = ($right | take $right_count | str join '')
  $"(if $left_count < ($left | length) { '…' })($before)▏($after)(if $right_count < ($right | length) { '…' })"
}

def "menu manage-header" [buffer: string, cursor: int, columns: int] {
  if not (menu has-fzf) { return $"命令： (menu edit-preview $buffer $cursor $columns)" }
  $"命令： (menu edit-preview $buffer $cursor $columns)(char newline)Enter 操作 · Esc 完成 · Backspace 返回(char newline)編輯可連按 Enter · ↑↓ / Tab 選擇(char newline)(menu navigation-hint)"
}

# The private session lets fzf apply repeated edits without returning to Reedline.
# Commit its buffer, cursor and undo stack on Esc, Backspace or another action.
def --env "menu manage-pick" [] {
  # The caller applies edits in this Nu session and reopens the updated preview.
  if not (menu has-fzf) {
    let columns = (try { (term size).columns } catch { 80 })
    return (menu pick (menu management) (menu manage-header (commandline) (commandline get-cursor) $columns))
  }
  let directory = (mktemp --directory)
  let file = ($directory | path join 'state.json')
  let columns = (try { (term size).columns } catch { 80 })
  try {
    let initial = {buffer: (commandline), cursor: (commandline get-cursor), undo: $env.GAMEPAD_UNDO, editing: false, close: false, error: null, columns: $columns}
    $initial | to json | save $file
    let private = (^chmod 600 $file | complete)
    if $private.exit_code != 0 { error make {msg: 'Unable to secure the editing session'} }
    let result = (menu pick (menu management) (menu manage-header $initial.buffer $initial.cursor $columns) --editor-state $file)
    let edited = (open $file)
    if $edited.buffer != $initial.buffer { commandline edit --replace $edited.buffer }
    commandline set-cursor $edited.cursor
    $env.GAMEPAD_UNDO = $edited.undo
    if $edited.error != null { error make {msg: $edited.error} }
    rm --recursive --permanent --force $directory
    $result
  } catch {|err|
    rm --recursive --permanent --force $directory
    error make $err
  }
}

def "menu navigation-hint" [--fuzzy, --browse] {
  if not (menu has-fzf) { return '' }
  let endpoints = (if $fuzzy { 'Home/End 搜尋首尾' } else { 'Home/End 首末項' })
  $"($endpoints) · PgUp/PgDn 分頁(char newline)Shift-Tab 上一項"
}

# Like Ctrl-O, edit a temporary copy and stage the result for review. nvim's
# final file newline is not part of the command; preserve any other newlines.
def --env "menu edit" [] {
  let file = (mktemp --suffix .nu)
  try {
    commandline | save --force --raw $file
    ^nvim $file
    if $env.LAST_EXIT_CODE == 0 {
      menu replace (open --raw $file | str replace --regex '\r?\n\z' '')
    }
  } catch {|err|
    rm --permanent --force $file
    error make $err
  }
  rm --permanent --force $file
}

const MENU_LAUNCHER = '^menu([ \t]+history([ \t]+--global)?|[ \t]+run[ \t]+(main|history_here|history_all))?$'

# Reverse before deduplication so the most recent spelling/order wins.
# --long supplies cwd/exit_status for SQLite history; keep multiline commands intact.
def "menu history-data" [--here, --status: string = 'all'] {
  shell history-rows --here=$here --status $status | menu history-items --here=$here --status $status
}

def "menu history-items" [--here, --status: string = 'all', --project: path] {
  let rows = ($in | default [])
  let current = $env.PWD
  # A typed launcher is recorded before its picker opens. Offering that same
  # launcher as the first result would send keyboard users back into the picker.
  $rows | reverse
  | where {|row|
    let directory = ($row.cwd? | default '')
    let code = $row.exit_status?
    ((($row.command | str trim) != '')
      and (($row.command | str trim) !~ $MENU_LAUNCHER)
      and (match $status { success => { $code == 0 }, failed => { ($code != null) and ($code != 0) }, _ => { true } })
      and ((not $here) or ($directory == $current))
      and (($project == null) or ($directory == $project) or ($directory | str starts-with $"($project | default '' | str trim -r -c '/')/")))
  }
  | uniq-by command
  | each {|row|
    let code = ($row.exit_status? | default '?')
    {label: $"[($code)] ($row.command)", command: $row.command, cwd: $row.cwd?}
  }
}

# Match literal text, including incomplete quotes, without evaluating history.
# Cursor indexes are grapheme clusters; substring indexes are UTF-8 bytes.
def "menu snippet-items" [buffer: string, cursor: int] {
  let rows = $in
  if $cursor <= 0 { return [] }
  let characters = ($buffer | split chars --grapheme-clusters)
  let prefix = ($characters | take $cursor | str join '' | str trim --left)
  if ($prefix | str trim | is-empty) { return [] }
  let right = ($characters | skip $cursor | str join '')
  let prefix_bytes = ($prefix | str length)
  let current = $env.PWD
  let candidates = ($rows | reverse
    | where {|row| $row.command | str trim --left | str starts-with $prefix }
    | each {|row|
      let tail = ($row.command | str trim --left | str substring $prefix_bytes..)
      # A bare 'git' must not match 'github'. Partial arguments ('git lo') do.
      if ($prefix !~ '\s') and ($tail !~ '^\s') { return null }
      let snippet = (if ($right != '') and ($tail | str ends-with $right) {
        $tail | str substring 0..<(($tail | str length) - ($right | str length))
      } else { $tail })
      if ($snippet | str trim | is-empty) { return null }
      let here = ($row.cwd? == $current)
      let scope = (if $here { '目前目錄' } else { '全域' })
      {label: $"[($scope)] ($snippet)", snippet: $snippet, here: $here}
    } | compact)
  # Preserve recency within each scope, and keep the local copy of duplicates.
  ($candidates | where here) | append ($candidates | where here == false)
  | uniq-by snippet
}

# Keep trailing spaces significant: "git " must not match "gitk".
def "menu input-prefix" [buffer: string, cursor: int] {
  $buffer | split chars --grapheme-clusters | take $cursor | str join '' | str trim --left
}

def "menu snippets" [] {
  let buffer = (commandline)
  let cursor = (commandline get-cursor)
  let prefix = (menu input-prefix $buffer $cursor)
  if ($prefix | str trim | is-empty) { return [] }
  shell history-rows --prefix $prefix | menu snippet-items $buffer $cursor
}

# Personal settings are data, outside the deployed scripts. Fail closed when absent.
def "menu local-list" [filename: string] {
  let file = ($env.GAMEPAD_CONFIG_DIR? | default $nu.default-config-dir | path join $filename)
  if not ($file | path exists) { return [] }
  let items = (try { open --raw $file | from nuon } catch { [] })
  if ($items | describe) =~ '^(list|table)' { $items } else { [] }
}

source gamepad-tools.nu
source gamepad-workflows.nu
source gamepad-tasks.nu
source gamepad-ai.nu

# Browsing does not change PWD or run hooks. Only 'use this directory' stages cd.
# to nuon quotes paths as Nu literals, including spaces, quotes and interpolation.
def "menu directories" [directory: path] {
  let directory = ($directory | path expand)
  let parent = ($directory | path dirname)
  [
    {label: '✓ 使用此目錄', path: $directory, kind: use}
    {label: '.. 上一層', path: $parent, kind: directory}
    {label: '~ 家目錄', path: $env.HOME, kind: directory}
    {label: '常用目錄（zoxide）', path: $directory, kind: frequent}
  ] | append (
    ls --all $directory | where {|entry| $entry.name | path type | $in == dir }
    | sort-by name | each {|entry|
      {label: ($entry.name | path basename), path: $entry.name, kind: directory}
    }
  )
}

def "menu frequent directories" [] {
  if (which zoxide | is-empty) { return [] }
  let result = (^zoxide query --list | complete)
  if $result.exit_code != 0 { return [] }
  $result.stdout | lines | where {|dir| $dir | path type | $in == dir }
  | each {|dir| {label: $dir, path: $dir} }
}

# Quote the complete pasted script as ONE argument; Nu must not expand its Bash
# variables, substitutions, redirections, or heredocs. Stage only: executing this
# external normally preserves the terminal and LAST_EXIT_CODE in the parent Nu.
# Bash inherits cwd/environment (including BASH_ENV, if configured), but does not
# load login/interactive profiles. Its cd/export/exit only affect the child.
def "menu bash-command" [text: string] {
  menu command bash [--noprofile --norc -c $text]
}

def "menu git-commit" [root: path] {
  let model = (menu ai commit-model)
  let recent = (^git -C $root log -15 '--format=%s' | complete)
  mut options = [{label: '留空，自己填寫', source: empty}]
  if $recent.exit_code == 0 {
    $options ++= [{label: '從最近的提交主旨挑選', source: recent}]
  }
  if $model != null {
    $options ++= [{label: 'Ollama 依差異產生主旨', source: ai}]
  }
  loop {
    let choice = (menu choose $options '提交訊息')
    if $choice.key != enter { return $choice }
    let source = $choice.item.source
    let subject = (match $source {
      empty => { '' }
      recent => {
        let subjects = ($recent.stdout | lines | each {|line| {label: $line} })
        let pick = (menu choose $subjects '最近的提交主旨')
        if $pick.key == cancel { return $pick }
        if $pick.key == back { continue }
        $pick.item.label
      }
      ai => { menu ai subject $model $root }
    })
    let command = (menu command git [-C $root commit -m $subject])
    if $source == ai {
      let preview = (menu ai preview $command $subject)
      if $preview.key == cancel { return $preview }
      if $preview.key == back { continue }
      if $preview.item.report? == true {
        if (menu ai report $command).key == cancel { return {key: cancel} }
      }
      if $preview.item.stage? != true { continue }
    }
    return {key: enter, command: $command, empty: ($source == empty)}
  }
}

def --env "menu run" [initial_action: string] {
  # Hand the terminal to fzf without leaving Reedline hints or menu rows behind.
  print --no-newline (ansi clear_screen_from_cursor_to_end)
  mut action = $initial_action
  mut in_tools = false
  mut directory = $env.PWD
  mut notice = ''
  mut history_query = (if $initial_action in [history_here history_all] { commandline } else { '' })
  mut history_status = 'all'
  mut file_query = ''
  mut root = ''
  loop {
    if $action == main and $in_tools { $action = 'more' }
    if $action == main {
      let title = (if (menu has-fzf) { $"($notice)命令選單：↑↓ / Tab 選擇 · → 展開參數 · Enter 選取 · ← / Esc 關閉(char newline)(menu navigation-hint)" } else { $"($notice)命令選單：" })
      let prefix = (menu input-prefix (commandline) (commandline get-cursor))
      let selected = (menu pick-actions (menu actions --prefix $prefix) $title)
      if $selected.key in [cancel back] { return }
      if $selected.item.command? != null {
        menu replace $selected.item.command
        return
      }
      $action = $selected.item.action
      $notice = ''
      if $action == git_commit {
        let result = (try {
          menu git-commit $selected.item.root
        } catch {|err| {key: back, notice: (menu ai clean $err.msg)} })
        if $result.key == cancel { return }
        if $result.key == enter {
          menu replace $result.command
          if $result.empty { commandline set-cursor ((commandline get-cursor) - 1) }
          return
        }
        $notice = ($result.notice? | default '') + (char newline)
        $action = 'main'
      }
      continue
    }
    if $action == manage {
      let selected = (menu manage-pick)
      if $selected.key == cancel { return }
      if $selected.key == back { $action = (menu parent $action); continue }
      $action = $selected.item.action
      continue
    }
    if $action in [insert_paths templates clipboard drafts tasks ai] {
      let is_ai = ($action == ai)
      let result = (try {
        match $action {
          insert_paths => {
            let selected = (menu select-paths '選路徑，插入目前指令')
            if $selected.key == enter { menu insert-arguments $selected.paths }
            $selected
          }
          templates => {
            let filled = (menu templates-menu)
            if $filled.key == enter { menu replace $filled.command }
            $filled
          }
          clipboard => { menu clipboard-menu }
          drafts => { menu drafts-menu }
          tasks => { menu tasks-menu }
          ai => { menu ai-menu }
        }
      } catch {|err|
        if $is_ai and $err.msg == 'Operation interrupted' { {key: cancel} } else { {key: back, notice: $err.msg} }
      })
      if $result.key != back { return }
      $notice = ($result.notice? | default '') + (char newline)
      $action = (menu parent $action)
      continue
    }
    if $action == clear {
      if (commandline | is-not-empty) { menu replace '' }
      return
    }
    if $action in (menu edit-actions) {
      menu edit-line $action
      $action = 'manage'
      continue
    }
    if $action == edit {
      menu edit
      return
    }
    if $action == bash {
      let text = (commandline)
      if ($text | str trim | is-empty) {
        $notice = $"請先將要用 Bash 執行的文字貼入命令列。(char newline)"
        $action = (menu parent $action)
        continue
      }
      if (which bash | is-empty) {
        $notice = $"找不到 Bash；請確認 bash 在 PATH 中。(char newline)"
        $action = (menu parent $action)
        continue
      }
      menu replace (menu bash-command $text)
      return
    }
    if $action == undo {
      if ($env.GAMEPAD_UNDO | is-not-empty) {
        let previous = ($env.GAMEPAD_UNDO | last)
        $env.GAMEPAD_UNDO = ($env.GAMEPAD_UNDO | drop 1)
        commandline edit --replace $previous.buffer
        commandline set-cursor $previous.cursor
      }
      return
    }
    if $action == add_favorite {
      let command = (commandline)
      if ($command | str trim | is-not-empty) {
        let favorites = (menu favorites)
        if not ($favorites | any {|item| $item.command == $command }) {
          $favorites | append {label: $command, command: $command}
          | save --force $env.GAMEPAD_FAVORITES_FILE
        }
      }
      return
    }
    if $action =~ '^git' {
      let repository = (menu git-root)
      if $repository == null {
        $notice = $"目前目錄不是 Git 專案，請先用「瀏覽目錄」切換到專案。(char newline)"
        $action = 'main'
        continue
      }
      $root = $repository
    } else if ($root == '') and ($action =~ '^(project|files)') {
      $root = (menu project-root)
    }
    let items = (match $action {
      favorites => { menu favorite-actions }
      remove_favorite => { menu favorites }
      command_tools => { menu command-tools }
      history_here => { menu history-data --here --status $history_status }
      history_all => { menu history-data --status $history_status }
      snippets => { menu snippets }
      directories => { menu directories $directory }
      frequent => { menu frequent directories }
      project => { menu project-items $root }
      project_recent => { menu project-recent $root }
      project_nur => { menu project-tasks $root nur }
      project_just => { menu project-tasks $root just }
      project_make => { menu project-tasks $root make }
      files => { [
        {label: '瀏覽目前目錄與子目錄', action: files_browser}
        {label: '搜尋專案檔案（含未追蹤檔案）', action: files_project}
      ] }
      files_browser => { menu file-entries $directory }
      files_project => { menu project-files $root }
      git => { menu git-items $root }
      git_files => { menu git-files $root }
      git_branches => { menu git-branches $root }
      tmux => { menu tmux-items }
      more => { menu more-actions --buffer (commandline) }
    })
    let is_history = ($action in [history_here history_all])
    let is_files = ($action in [files_browser files_project])
    if ($items | is-empty) and (not $is_history) and (not $is_files) {
      $notice = (if $action == snippets {
        $"找不到可接續的歷史片段；請先輸入曾使用的指令前綴。(char newline)"
      } else { $"沒有可用項目，請選擇其他功能。(char newline)" })
      $action = (menu parent $action)
      continue
    }
    let fuzzy = ($is_history or ($action in [snippets files_project git_files git_branches project_recent tmux]))
    let context = (if $action == command_tools { '命令列工具 · ' } else if $action == favorites { '收藏命令 · ' } else if $action == snippets {
      $"插入歷史片段：依游標前文字比對 · 目前目錄優先(char newline)"
    } else if $action =~ '^(project|git|files_project)' { $"專案：($root)(char newline)" } else { '' })
    let title = (if not (menu has-fzf) {
      match $action {
        files_browser => { $"檔案：目錄瀏覽 · ($directory)" }
        files_project => { $"($context)檔案：專案搜尋" }
        directories => { $directory }
        history_here | history_all => {
          let scope = (if $action == history_here { '目前目錄' } else { '全域' })
          let status = (match $history_status { success => { '成功' }, failed => { '失敗或中斷' }, _ => { '全部' } })
          $"歷史：($scope) / ($status)"
        }
        _ => { $"($context)($notice)選擇項目" }
      }
    } else if $action == files_browser {
      $"檔案：目錄瀏覽 · ($directory)(char newline)Tab 切換專案搜尋 · ↑↓ 選擇 · ← / Backspace 上一層 · → / Enter 進入 · Esc 關閉"
    } else if $action == files_project {
      $"($context)檔案：專案搜尋 · Tab 切換目錄瀏覽(char newline)輸入文字搜尋 · ↑↓ 選擇 · Enter 確認 · Backspace 刪字／空白返回 · Esc 關閉"
    } else if $action == directories {
      $"($directory)(char newline)← / Backspace 上一層 · → / Enter 進入 · Esc 關閉"
    } else if $is_history {
      let scope = (if $action == history_here { '目前目錄' } else { '全域' })
      let status = (match $history_status { success => { '成功' }, failed => { '失敗或中斷' }, _ => { '全部' } })
      $"歷史：($scope) / ($status) · ← 目前目錄 / → 全域 · Tab 切換狀態(char newline)Ctrl-P 或目前目錄再按 ← 依程式篩選(char newline)輸入文字模糊搜尋 · ↑↓ 選擇 · Enter 確認 · Backspace 刪字／空白返回 · Esc 關閉"
    } else if $fuzzy {
      $"($context)($notice)輸入文字搜尋 · ↑↓ / Tab 選擇 · Enter 確認 · Backspace 刪字／空白返回 · Esc 關閉"
    } else {
      $"($context)($notice)↑↓ / Tab 選擇 · → / Enter 確認 · ← / Backspace 返回上一層 · Esc 關閉"
    })
    let header = $"($title)(char newline)(menu navigation-hint --fuzzy=$fuzzy --browse=($action in [directories files_browser]))"
    let selected = (menu pick $items $header --shortcuts (if $action in [more favorites command_tools] { 'tools' } else { '' }) --browse=($action in [directories files_browser]) --fuzzy=$fuzzy --history-controls=$is_history --file-controls=$is_files --query (if $is_history { $history_query } else if $action == files_project { $file_query } else { '' }))
    if $selected.key == cancel { return }
    $notice = ''
    if $is_files and ($selected.key == tab) {
      if $action == files_project { $file_query = $selected.query }
      $action = (if $action == files_browser { 'files_project' } else { 'files_browser' })
      continue
    }
    if $is_history and ($selected.key == programs or ($action == history_here and $selected.key == left and (menu has-fzf))) {
      $history_query = $selected.query
      let choice = (menu history-program-menu --global=($action == history_all) --initial-status $history_status)
      if $choice.key == back { continue }
      if $choice.key == enter { menu replace $choice.command }
      return
    }
    if $is_history and ($selected.key in [left right tab]) {
      $history_query = $selected.query
      if $selected.key == tab {
        $history_status = (match $history_status { all => { 'success' }, success => { 'failed' }, _ => { 'all' } })
      } else {
        $action = (if $selected.key == left { 'history_here' } else { 'history_all' })
      }
      continue
    }
    if $selected.key == back {
      if $action == more { $in_tools = false }
      if $is_history { $history_query = '' }
      if $action == files_project { $file_query = '' }
      if ($action in [directories files_browser]) and ($directory != ($directory | path dirname)) {
        $directory = ($directory | path dirname)
      } else { $action = (menu parent $action) }
      continue
    }
    if $selected.item.action? != null {
      if $action == more { $in_tools = true }
      $action = $selected.item.action
      continue
    }
    if $action in [directories files_browser] {
      if $selected.key == left {
        $directory = ($directory | path dirname)
      } else if $selected.item.kind == frequent {
        $action = 'frequent'
      } else if $selected.item.kind == use {
        menu replace $"cd ($directory | to nuon)"
        return
      } else if $selected.item.kind == file {
        menu replace (menu command nvim [-- $selected.item.path])
        return
      } else {
        $directory = $selected.item.path
      }
      continue
    }
    if $action == frequent {
      $directory = $selected.item.path
      $action = 'directories'
      continue
    }
    if $action == remove_favorite {
      $items | drop nth $selected.index | save --force $env.GAMEPAD_FAVORITES_FILE
      $action = 'favorites'
      continue
    }
    if $action == snippets {
      menu insert $selected.item.snippet
      return
    }
    if ($selected.item.parameters? | default [] | is-not-empty) {
      let filled = (menu fill-template $selected.item)
      if $filled.key == enter { menu replace $filled.command; return }
      if $filled.key == cancel { return }
      continue
    }
    menu replace $selected.item.command
    return
  }
}

# Inspect literal words only. File names and operands are not subcommands.
def "menu command-group" [command: string] {
  let program = (menu history-program $command)
  let group = if $program in [git go docker podman kubectl cargo npm pnpm yarn pip uv just make tmux] {
    let sub = ($command | str trim --left | parse -r '^\S+[ \t]+(?<sub>[a-zA-Z][\w:-]*)(?:\s|$)' | get -o 0.sub)
    if $sub == null { $program } else { $"($program) ($sub)" }
  } else { $program }
  {program: $program, group: $group}
}

# Reuse one history and Git snapshot while moving between both levels.
def "menu pick-actions" [home: list<record>, title: string] {
  mut expanded = []
  loop {
    let main = ($expanded | is-empty)
    let selected = if $main {
      menu pick $home $title --variants --shortcuts home
    } else {
      menu pick $expanded '更多推薦 · 依分數排序 · → 展開參數 · Enter 選取 · ← 返回' --variants --shortcuts list
    }
    if $selected.key == back and not $main { $expanded = []; continue }
    if $selected.key in [cancel back] { return $selected }
    if $selected.item.action? == matching_templates {
      let filled = (menu templates-menu $selected.item.templates)
      if $filled.key == back { continue }
      if $filled.key == cancel { return $filled }
      return {key: enter, item: {command: $filled.command}}
    }
    if $selected.item.action? == recommendations {
      $expanded = $selected.item.ranked
      continue
    }
    if $selected.key == right and ($selected.item.variants? | default [] | length) > 1 {
      let choice = (menu pick $selected.item.variants $"($selected.item.group) 其他參數 · ← 返回 · Enter 選取" --shortcuts list)
      if $choice.key == back { continue }
      return $choice
    }
    return $selected
  }
}

def "menu recommendation-label" [item: record, section: string] {
  let n = ($item.variants | length)
  let suffix = if $n > 1 { $" · ($n) 種參數" } else { '' }
  $item | insert label $"($item.command)  〔($section)〕($suffix)"
}

# Rows are newest first. A gap in SQLite IDs means the project filter
# skipped intervening commands. Never learn a transition across that gap.
def "menu next-commands" [rows: list<record>, groups: list<record>] {
  let current = $rows.0.group
  let now = ((date now | into int) // 1_000_000)
  let pairs = ($rows | where group == $current and position > 0 | each {|before|
    let after = ($rows | get ($before.position - 1))
    if $before.cwd != $after.cwd or $before.session_id? != $after.session_id? { return null }
    if $before.id? != null and $after.id? != ($before.id + 1) { return null }
    # Halve the weight after a month, or 100 entries on older databases.
    let age = if $after.started_ms? != null {
      ([0 ($now - $after.started_ms)] | math max) / 2592000000
    } else { $after.position / 100 }
    $after | insert weight (1 / (1 + $age)) | insert repeated ($after.command == $before.command)
  })
  if ($pairs | length) < 2 { return [] }
  # Include failures and repeats in the denominator, never as predictions.
  let total = ($pairs | get weight | math sum)
  $pairs | where {|r| not $r.repeated and $r.command != $rows.0.command and ($r.exit_status? | default 0) == 0 }
  | group-by command --to-table | where {|g| ($g.items | length) >= 2 }
  | each {|g|
    let share = ($g.items | get weight | math sum) / $total
    if $share < 0.15 { return null }
    {rank: (0 - $share), position: $g.items.0.position, group: $g.items.0.group, command: $g.command}
  } | sort-by rank position | uniq-by group
  | each {|match|
    let group = ($groups | where group == $match.group | get -o 0)
    if $group != null and ($match.command in ($group.variants | get command)) {
      $group | update command $match.command
    }
  } | take 2
}

def --env "menu global-commands" [] {
  let database = (shell history-database)
  if $database == null or not ($database | path exists) { return [] }
  let allowed = (menu local-list gamepad-global.nuon)
  if ($allowed | is-empty) or ($allowed | any {|cmd| ($cmd | describe) != string or $cmd =~ '[[:cntrl:]]' }) { return [] }
  let cache = $env.GAMEPAD_GLOBAL_CACHE?
  let now = (date now)
  if $cache.database? == $database and $cache.allowed? == $allowed and $cache.at <= $now and $now - $cache.at < 30sec {
    return $cache.items
  }
  let items = (try {
    shell global-usage $database | where command in $allowed
    | each {|row|
      let variant = {label: $row.command, command: $row.command}
      menu command-group $row.command | merge {command: $row.command, variants: [$variant]}
    }
  } catch { return [] })
  $env.GAMEPAD_GLOBAL_CACHE = {database: $database, allowed: $allowed, at: $now, items: $items}
  $items
}

# Respect the same two-groups-per-program limit as local recommendations.
def "menu global-picks" [items: list<record>, local: list<record>, limit: int, --expanded] {
  mut picks = []
  for item in $items {
    if ($local | any {|g| $g.group == $item.group }) { continue }
    let used = ($local | where program == $item.program | length)
    if not $expanded and $used + ($picks | where program == $item.program | length) >= 2 { continue }
    $picks = ($picks | append (menu recommendation-label $item 全域))
    if ($picks | length) == $limit { break }
  }
  $picks
}

# Promote one alternative per program, retaining → for every spelling.
def "menu frequent-variants" [rows: list<record>, home: list<record>] {
  let singles = ($home | group-by program --to-table
    | where {|g| ($g.items | length) == 1 and ($g.items.0.variants | length) > 1 }
    | each {|g| $g.items.0.group })
  if ($singles | is-empty) { return [] }
  let shown = ($home | get command)
  $rows | where {|r| ($r.group in $singles and $r.command not-in $shown
    and ($r.exit_status? | default 0) == 0 and ($r.command | str length) >= 12) }
  | group-by command --to-table | where {|g| ($g.items | length) >= 2 }
  | each {|g|
    let row = $g.items.0
    let score = ($g.items | length) / (1 + $row.position / 50)
    {rank: (0 - $score), program: $row.program, group: $row.group, command: $g.command}
  } | sort-by rank | uniq-by program | take 2
  | each {|item|
    {command: $item.command, group: $item.group,
      program: $item.program, variants: [], label: $"($item.command)  〔常用參數〕"}
  }
}

# Parse each distinct command once, retaining every occurrence in history order.
def "menu recommendation-rows" [project: path, --here, --prefix: string = ''] {
  let child = $"($project | str trim -r -c '/')/"
  let filtered = ($in | reverse | where {|row|
    let cwd = ($row.cwd? | default '')
    let text = ($row.command | str trim --left)
    ($cwd == $project or (not $here and ($cwd | str starts-with $child))) and (
      $text != '' and ($text | str starts-with $prefix) and ($text | str trim --right) !~ $MENU_LAUNCHER
    )
  } | take 500)
  if ($filtered | is-empty) { return [] }
  let keys = ($filtered | get command | uniq | each {|cmd|
    let key = if $prefix == '' { menu command-group $cmd } else {
      {group: ($cmd | str trim --left), program: (menu history-program $cmd)}
    }
    {command: $cmd, key: $key}
  } | transpose --header-row --as-record)
  $filtered | enumerate | each {|entry|
    $entry.item | merge ($keys | get $entry.item.command) | insert position $entry.index
  }
}

def "menu recommendations" [
  project: path, --here, --height: int = 24, --git-count: int = 0,
  --global-items: list<record> = [], --prefix: string = '', --exclude: list<string> = []
] {
  $in | menu recommendation-rows $project --here=$here --prefix $prefix
  | menu rank-recommendations $height $git_count $global_items $prefix $exclude
}

def "menu rank-recommendations" [
  height: int, git_count: int, global_items: list<record>, prefix: string, exclude: list<string>
] {
  let rows = $in
  let now = ((date now | into int) // 1_000_000)
  let expanded = $prefix != ''
  let portable = if $expanded {
    $global_items | where {|item| $item.command | str starts-with $prefix } | update group {|item| $item.command }
  } else {
    $global_items | uniq-by group
  }
  let limits = if $height < 24 {
    {最近: 3, 常用: 1}
  } else if $git_count >= 4 {
    {最近: 4, 常用: 2}
  } else if $height >= 40 {
    {最近: 6, 常用: 4}
  } else {
    {最近: 5, 常用: 3}
  }
  let capacity = $limits.最近 + $limits.常用
  # Keep the full sequence for next-command prediction, even if the most
  # recent command is already represented by a Git action.
  let eligible = if ($exclude | is-empty) { $rows } else {
    $rows | where {|row| ($row.command | str trim | str replace -r '^\^git ' 'git ') not-in $exclude }
  }
  if ($eligible | is-empty) {
    return (menu global-picks $portable [] $capacity --expanded=$expanded)
  }
  let groups = ($eligible | group-by group --to-table | each {|g|
    let latest = $g.items.0
    let known = ($g.items | where {|r| $r.exit_status? != null })
    let success = if ($known | is-empty) { 0.5 } else {
      ($known | where exit_status == 0 | length) / ($known | length)
    }
    # Recency halves after a week, or ten entries without SQLite timestamps.
    let age = if $latest.started_ms? != null {
      ([0 ($now - $latest.started_ms)] | math max) / 604800000
    } else { $latest.position / 10 }
    let count = ($g.items | length)
    let local = ($g.items | where cwd == $env.PWD | length) / $count
    let score = 40 / (1 + $age) + 30 * $count / ($count + 3) + 20 * $local + 10 * $success
    {program: $latest.program, group: $g.group, command: $latest.command,
      position: $latest.position, count: $count, score: $score,
      variants: ($g.items | uniq-by command | each {|r| {label: $r.command, command: $r.command} })}
  })
  let ranked = ($groups | sort-by score --reverse)
  # Prefix filtering removes intervening commands, so adjacency is meaningless.
  let next = if $expanded { [] } else { menu next-commands $rows $groups }
  mut picks = ($next | each {|item| menu recommendation-label $item '下一步' })
  let remaining = ($limits | update 最近 ($limits.最近 - ($next | length)))
  # Fill unused frequent slots with recent groups when history is sparse.
  for section in [最近 常用 補足] {
    let limit = if $section == 補足 { $capacity - ($picks | length) } else { $remaining | get $section }
    if $limit == 0 { continue }
    let candidates = if $section != 常用 {
      $groups
    } else {
      $ranked | where count > 1
    }
    mut added = 0
    for item in $candidates {
      let chosen = $picks
      if ($chosen | any {|p| $p.group == $item.group }) { continue }
      if not $expanded and ($chosen | where program == $item.program | length) >= 2 { continue }
      $picks = ($picks | append (menu recommendation-label $item (if $section == 常用 { '常用' } else { '最近' })))
      $added += 1
      if $added == $limit { break }
    }
  }
  # Reserve the final slot for a proven long variant when one is available.
  # Keep at least one slot per selected group when there is spare capacity.
  if not $expanded {
    let base = ($picks | take ($capacity - 1))
    let extras = (menu frequent-variants $eligible $base)
    if ($extras | is-not-empty) {
      $picks = ($base | append ($extras | take ($capacity - ($base | length))))
    }
  }
  let more = ($groups | length) > ($picks | uniq-by group | length)
  let free = $capacity - ($picks | length)
  if $free > 0 {
    let local = ($groups | append ($picks | where {|item| ($item.variants | is-empty) }))
    let global = (menu global-picks $portable $local $free --expanded=$expanded)
    $picks = ($picks | append $global)
  }
  if $more {
    # Rank all groups independently of the homepage diversity cap.
    let top = ($ranked | take 20 | each {|item| menu recommendation-label $item $"($item.count) 次" })
    $picks = ($picks | append {label: '更多推薦…', action: recommendations, ranked: $top})
  }
  $picks
}

def "menu project-rows" [project: path, here: bool, prefix: string] {
  shell history-rows --project $project --here=$here --recommendations --prefix $prefix
  | menu recommendation-rows $project --here=$here --prefix $prefix
}

# Limit root reuse to menu discovery. Explicit Git operations resolve afresh.
def --env "menu cached-git-root" [] {
  let now = (date now)
  let key = {cwd: $env.PWD, git_dir: $env.GIT_DIR?, work_tree: $env.GIT_WORK_TREE?}
  let cache = $env.GAMEPAD_ROOT_CACHE?
  if $cache.key? == $key and $cache.at <= $now {
    let age = $now - $cache.at
    if $cache.root == null {
      if $age < 10sec { return null }
    } else if $age < 5min and ($cache.root | path join '.git' | path exists) {
      # Linked worktrees have a .git file instead of a directory.
      return $cache.root
    }
  }
  let root = (menu git-root)
  $env.GAMEPAD_ROOT_CACHE = {key: $key, at: $now, root: $root}
  $root
}

# The latest ID catches appends. Also detect edits and deletions in either
# SQLite file, including updates to exit_status from another shell.
def "menu history-revision" [] {
  let db = (shell history-database)
  if $db == null or not ($db | path exists) { return null }
  try {
    let wal = $db + '-wal'
    let latest = (open $db | query db 'SELECT max(id) AS latest FROM history' | get 0.latest)
    let files = if ($wal | path exists) { [$db $wal] } else { [$db] }
    {latest: $latest, files: (ls ...$files | select name size modified)}
  } catch { null }
}

def --env "menu actions" [--prefix: string = ''] {
  let root = (menu cached-git-root)
  let project = ($root | default $env.PWD)
  let need_git = $root != null and ($prefix == '' or $prefix =~ '^\^?git(\s|$)')
  let cache = $env.GAMEPAD_GIT_CACHE?
  let now = (date now)
  let reuse = $need_git and $cache.root? == $root and $cache.at <= $now and $now - $cache.at < 3sec
  let height = (try { (term size).rows } catch { 24 })
  let global = (menu global-commands)
  let revision = (menu history-revision)
  let key = {cwd: $env.PWD, root: $root, prefix: $prefix, height: $height, history: $revision, global: $global}
  let saved = $env.GAMEPAD_RECOMMENDATION_CACHE?
  let candidate = $revision != null and $saved.key? == $key and $saved.at <= $now and $now - $saved.at < 60sec

  # On a cold read prepare history alongside Git. On a possible hit only
  # refresh expired Git status, then compare the actual actions before reuse.
  let snapshot = if $need_git and not $reuse and not $candidate {
    let results = ([git history] | par-each --threads 2 --keep-order {|task|
      if $task == git { {git: (menu git-actions $root)} } else {
        {rows: (menu project-rows $project false $prefix)}
      }
    })
    $results.0 | merge $results.1
  } else {
    let git = if not $need_git { [] } else if $reuse { $cache.items } else { menu git-actions $root }
    {git: $git}
  }
  if $need_git and not $reuse and $snapshot.git != null {
    $env.GAMEPAD_GIT_CACHE = {root: $root, at: $now, items: $snapshot.git}
  }
  let git = ($snapshot.git | default [])
  let recent = if $candidate and $saved.git == $git {
    $saved.items
  } else {
    let excluded = ($git | where {|item| $item.command? != null }
      | each {|item| $item.equivalents | append $item.command } | flatten)
    let portable = ($global | where command not-in $excluded)
    let rows = ($snapshot.rows? | default { menu project-rows $project ($root == null) $prefix })
    let ranked = ($rows | menu rank-recommendations $height ($git | length) $portable $prefix $excluded)
    if $revision != null and $snapshot.git != null {
      $env.GAMEPAD_RECOMMENDATION_CACHE = {key: $key, at: $now, git: $git, items: $ranked}
    }
    $ranked
  }
  # Offer only templates relevant to a typed program or a visible recommendation.
  let templates = (menu configured-templates | where {|item|
    let lead = ($item.command | split row '{{' | first | str trim)
    if $prefix != '' {
      ($prefix == (menu history-program $lead) or ($prefix | str contains ' ')) and ($item.command | str starts-with $prefix)
    } else {
      $recent | any {|r| $r.command? == $lead or (($r.command? | default '') | str starts-with ($lead + ' ')) }
    }
  })
  mut items = ($recent | append $git)
  if ($templates | is-not-empty) {
    $items ++= [{shortcut: 't', label: '重新填寫參數…', action: matching_templates, templates: $templates}]
  }
  if ($items | is-empty) {
    return (menu more-actions --buffer (try { commandline } catch { $prefix }))
  }
  $items | append {shortcut: 'm', label: '其他工具…', action: more}
}

def --env "menu more-actions" [--buffer: string = ''] {
  let repo = (menu cached-git-root)
  let root = ($repo | default { menu non-git-project-root })
  let project = ((menu project-items $root | length) > 1 or (menu project-recent $root --probe | is-not-empty))
  let tmux = (which tmux | is-not-empty)
  [
    {shortcut: 'f', label: '收藏命令', action: favorites}
    {shortcut: 'h', label: '歷史搜尋', action: history_here}
    (if ($buffer | str trim | is-not-empty) { {shortcut: 's', label: '依目前指令插入歷史片段', action: snippets} })
    (if $project { {shortcut: 'p', label: '本專案操作', action: project} })
    (if $repo != null { {shortcut: 'g', label: 'Git 工具', action: git} })
    (if (which nvim | is-not-empty) { {shortcut: 'e', label: '選檔案，用 nvim 開啟', action: files} })
    {shortcut: 'd', label: '瀏覽目錄', action: directories}
    {shortcut: 'i', label: '選檔案／目錄，插入目前指令', action: insert_paths}
    (if $tmux { {shortcut: 't', label: 'tmux 工作區切換', action: tmux} })
    (if $tmux { {shortcut: 'k', label: 'tmux 任務', action: tasks} })
    {shortcut: 'c', label: '剪貼簿與 cb 暫存', action: clipboard}
    {shortcut: 'n', label: '命令列工具', action: command_tools}
    {shortcut: 'a', label: 'AI 助手（Ollama）', action: ai}
  ] | compact
}

def "menu favorite-actions" [] {
  let favorites = (menu favorites)
  $favorites | append ([
    {shortcut: 'r', label: '參數化收藏與範本', action: templates}
    {shortcut: 'a', label: '收藏目前命令', action: add_favorite}
    (if ($favorites | is-not-empty) { {shortcut: 'x', label: '移除收藏', action: remove_favorite} })
  ] | compact)
}

def "menu command-tools" [] {
  [
    {shortcut: 'u', label: '復原選單變更', action: undo}
    {shortcut: 'x', label: '清空命令列', action: clear}
    (if (which nvim | is-not-empty) { {shortcut: 'e', label: '用 nvim 編輯命令列', action: edit} })
    {shortcut: 's', label: '命令草稿（暫存／恢復）', action: drafts}
    {shortcut: 'b', label: '用 Bash 執行目前文字（先預覽）', action: bash}
    {shortcut: 'm', label: '游標與文字編輯', action: manage}
  ] | compact
}

def "menu management" [] {
  [
    {label: '清空命令列', action: clear}
    {label: '復原選單變更', action: undo}
    {label: '游標移到目前行首', action: line_start}
    {label: '游標移到目前行尾', action: line_end}
    {label: '刪除前一個詞（依空白分隔）', action: delete_word}
    {label: '游標左移一字元', action: previous_char}
    {label: '游標右移一字元', action: next_char}
    {label: '游標移到前一個詞', action: previous_word}
    {label: '游標移到下一個詞', action: next_word}
    {label: '刪除後一個詞（依空白分隔）', action: delete_next_word}
    {label: '刪除游標前一字元', action: delete_previous_char}
    {label: '刪除游標後一字元', action: delete_next_char}
  ]
}

# Remove the previous Reedline launcher when re-sourcing this file.
$env.config.menus = ($env.config.menus | where name != gamepad_menu)

# Keep menus compact, and give menu navigation priority over history hints.
$env.config.menus = ($env.config.menus | each {|menu|
  if $menu.name == ide_completion_menu {
    $menu | update type ($menu.type | merge {
      max_completion_width: 60, max_completion_height: 10
      max_description_width: 60, max_description_height: 10
      description_mode: prefer_right
    })
  } else { $menu }
})
# Override the built-in history_menu by name: Nu restores omitted default names.
$env.config.keybindings = ($env.config.keybindings | where {|binding|
  ($binding.name !~ '^gamepad_') and not (
    (($binding.modifier | str lowercase) == 'control') and ($binding.keycode == 'char_r')
  )
} | append [
  {
    name: gamepad_menu, modifier: none, keycode: esc, mode: [emacs]
    # MenuUp only applies to an open completion menu. Close that menu before
    # repainting; otherwise ExecuteHostCommand opens fzf and ends this event chain.
    event: [
      {until: [{send: menuup}, {send: executehostcommand, cmd: 'menu run main'}]}
      {send: esc}
    ]
  }
  {
    name: history_menu, modifier: control, keycode: char_r, mode: [emacs vi_insert vi_normal]
    event: {send: executehostcommand, cmd: 'menu run history_here'}
  }
  {
    name: gamepad_accept, modifier: none, keycode: enter, mode: [emacs]
    # Accept a completion without submitting it; normal Enter submits the line.
    event: {until: [{send: menuaccept}, {send: enter}]}
  }
  {
    name: gamepad_left, modifier: none, keycode: left, mode: [emacs]
    event: {until: [{send: menupageprevious}, {send: menuleft}, {send: left}]}
  }
  {
    name: gamepad_right, modifier: none, keycode: right, mode: [emacs]
    event: {until: [{send: menupagenext}, {send: menuright}, {send: historyhintcomplete}, {send: right}]}
  }
])
