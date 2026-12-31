# Read-only discovery for the controller menu. Every command returned here is
# staged for review by gamepad.nu; discovery never runs a project task.
def "menu command" [program: string, args: list<string>] {
  [$"^($program)"] | append ($args | each {|arg| $arg | to nuon }) | str join ' '
}

def "menu at" [directory: path, command: string] {
  if $directory == $env.PWD { $command } else { $"cd ($directory | to nuon); ($command)" }
}

def "menu git-root" [directory?: path] {
  if (which git | is-not-empty) {
    let result = (^git -C ($directory | default $env.PWD) rev-parse --show-toplevel | complete)
    if $result.exit_code == 0 { return ($result.stdout | str trim -r -c "\n") }
  }
  null
}

def "menu project-root" [] {
  let repository = (menu git-root)
  $repository | default { menu non-git-project-root }
}

def "menu non-git-project-root" [] {
  mut directory = $env.PWD
  loop {
    if ([go.mod nurfile justfile Justfile .justfile Makefile package.json] | any {|name|
      $directory | path join $name | path exists
    }) { return $directory }
    let parent = ($directory | path dirname)
    if $parent == $directory { return $env.PWD }
    $directory = $parent
  }
}

def "menu checked" [program: string, args: list<string>] {
  let result = (run-external $program ...$args | complete)
  if $result.exit_code != 0 {
    error make {msg: $"($program): ($result.stderr | str trim)"}
  }
  $result.stdout
}

def "menu project-items" [root: path] {
  mut items: list<any> = [{label: '最近的專案執行命令', action: project_recent}]
  if ($root | path join go.mod | path exists) {
    $items ++= ([
      {label: 'Go：執行本專案', args: [run .]}
      {label: 'Go：編譯全部套件', args: [build ./...]}
      {label: 'Go：測試全部套件', args: [test ./...]}
      {label: 'Go：測試資料競爭', args: [test -race ./...]}
    ] | each {|item|
      {label: $item.label, command: (menu at $root (menu command go $item.args))}
    })
  }
  for task in [
    {files: [nurfile], label: 'nur 任務', action: project_nur}
    {files: [justfile Justfile .justfile], label: 'just 任務', action: project_just}
    {files: [Makefile], label: 'Makefile 任務', action: project_make}
  ] {
    if ($task.files | any {|name| $root | path join $name | path exists }) {
      $items ++= [{label: $task.label, action: $task.action}]
    }
  }
  $items
}

def "menu project-recent" [root: path, --probe] {
  shell history-rows --project $root --recommendations=$probe | menu history-items --project $root
  | where command =~ '^\s*\^?(go|nur|just|make|npm|pnpm|yarn|bun|cargo)(\s|$)'
  | each {|row|
    {label: $row.label, command: (menu at $row.cwd $row.command)}
  }
}

def "menu project-tasks" [root: path, runner: string] {
  let names = (if $runner == just {
    let data = (menu checked just [--justfile ($root | path join (
      [justfile Justfile .justfile] | where {|name| $root | path join $name | path exists } | get 0
    )) --no-dotenv --dump --dump-format json] | from json)
    $data.recipes | transpose name data | where {|row| not ($row.data.private? | default false) } | get name
  } else if $runner == nur {
    # Some nur versions have no --nurfile flag. Discover from the project root,
    # just as the staged task will run, without changing the caller's directory.
    do { cd $root; menu checked nur [--list --quiet] }
    | lines | where {|name| $name | str trim | is-not-empty }
  } else {
    open --raw ($root | path join Makefile) | lines
    | parse --regex '^(?<name>[A-Za-z0-9][A-Za-z0-9_.-]*)\s*:(?:[^=]|$)'
    | get name | uniq
  })
  $names | each {|name|
    {label: $name, command: (menu at $root (menu command $runner [$name]))}
  }
}

def "menu file-entries" [directory: path] {
  [{label: '.. 上一層', path: ($directory | path dirname), kind: directory}]
  | append (
    ls --all $directory | where {|entry| $entry.name | path type | $in in [dir file] }
    | sort-by type name | each {|entry|
      let is_dir = (($entry.name | path type) == dir)
      {label: $"(if $is_dir { '📁 ' } else { '' })($entry.name | path basename)", path: $entry.name, kind: (if $is_dir { 'directory' } else { 'file' })}
    }
  )
}

def "menu project-files" [root: path] {
  let paths = (if ($root | path join .git | path exists) {
    menu checked git [-C $root ls-files --cached --others --exclude-standard -z]
    | split row (char nul) | where {|name| $name != '' } | uniq
    | each {|name| $root | path join $name }
  } else {
    # Keep glob metacharacters in the project directory literal.
    do { cd $root; glob '**/*' --no-dir --exclude ['**/.git/**' '**/node_modules/**' '**/target/**' '**/vendor/**'] }
  })
  $paths | where {|name| ($name | path type) == file } | sort
  | each {|name|
    {label: ($name | path relative-to $root), path: $name, command: (menu command nvim [-- $name])}
  }
}

# Porcelain v2 quotes newlines in paths. Count the index and worktree
# columns separately so a partially staged file appears in both diffs.
def "menu git-actions" [root: path] {
  let args = [--no-optional-locks -C $root status --porcelain=v2 --branch]
  let status = (if (which timeout | is-empty) {
    ^git ...$args | complete
  } else {
    ^timeout 0.25s git ...$args | complete
  })
  if $status.exit_code != 0 { return null }
  let rows = ($status.stdout | lines)
  let staged = ($rows | where $it =~ '^[12u] [^.]' | length)
  let modified = ($rows | where $it =~ '^[12u] .[^.]' | length)
  let tracking = ($rows | parse -r '^# branch\.ab \+(?<ahead>\d+) -(?<behind>\d+)$')
  mut items = []
  if $modified > 0 {
    $items ++= [{shortcut: 'd', equivalents: ['git diff' 'git diff --'], label: $"($modified) 個檔案已修改 → 看差異", command: (menu command git [-C $root diff --])}]
  }
  if $staged > 0 {
    $items ++= [{shortcut: 's', equivalents: ['git diff --cached' 'git diff --staged' 'git diff --cached --'], label: $"($staged) 個檔案已暫存 → 看已暫存的差異", command: (menu command git [-C $root diff --cached --])}]
    $items ++= [{shortcut: 'c', label: '提交已暫存變更…', action: git_commit, root: $root}]
  }
  for branch in $tracking {
    if $branch.ahead != '0' {
      $items ++= [{shortcut: 'u', equivalents: ['git push'], label: $"推送（領先 ($branch.ahead)）", command: (menu command git [-C $root push])}]
    }
    if $branch.behind != '0' {
      $items ++= [{shortcut: 'l', equivalents: ['git pull --ff-only'], label: $"拉取（落後 ($branch.behind)）", command: (menu command git [-C $root pull --ff-only])}]
    }
  }
  $items
}

def "menu git-items" [root: path] {
  # Check the repository now, rather than showing commands that will all fail.
  menu checked git [-C $root rev-parse --git-dir] | ignore
  [
    {label: '狀態與目前分支', args: [status --short --branch]}
    {label: '尚未暫存的差異', args: [diff --]}
    {label: '已暫存的差異', args: [diff --cached --]}
    {label: '最近 30 筆提交', args: [log --oneline --decorate '-30']}
    {label: '列出本機分支', args: [branch --list]}
  ] | each {|item|
    {label: $item.label, command: (menu command git ([--no-pager -C $root] ++ $item.args))}
  } | append [
    (if (which nvim | is-not-empty) { {label: '選擇變更檔案，用 nvim 開啟', action: git_files} })
    {label: '選擇分支切換', action: git_branches}
  ] | compact
}

def "menu git-files" [root: path] {
  let fields = (menu checked git [-C $root status --porcelain=v1 -z --untracked-files=all] | split row (char nul))
  mut files = []
  mut skip = false
  for field in $fields {
    if $skip { $skip = false; continue }
    if $field == '' { continue }
    let status = ($field | str substring 0..1)
    let name = ($field | str substring 3..)
    let path = ($root | path join $name)
    if ($path | path type) == file {
      $files ++= [{label: $"($status) ($name)", command: (menu command nvim [-- $path])}]
    }
    # In -z format renames/copies have destination first, then a second NUL field.
    $skip = ($status =~ '[RC]')
  }
  $files
}

def "menu git-branches" [root: path] {
  menu checked git [-C $root for-each-ref '--format=%(refname:short)' refs/heads]
  | lines | each {|name|
    {label: $name, command: (menu command git [-C $root switch -- $name])}
  }
}

def "menu tmux-items" [] {
  let result = (^tmux list-panes -a -F "#{session_id}\t#{window_id}\t#{pane_id}\t#{session_name}:#{window_index}.#{pane_index} #{pane_current_command}" | complete)
  let inside = ($env.TMUX? | default '' | is-not-empty)
  let panes = (if $result.exit_code == 0 {
    $result.stdout | lines
    | parse --regex '^(?<session>\$[0-9]+)\t(?<window>@[0-9]+)\t(?<pane>%[0-9]+)\t(?<label>.*)$'
    | each {|pane|
      let select = (if $inside { 'switch-client' } else { 'attach-session' })
      {label: $pane.label, command: (menu command tmux [
        $select -t $pane.session ';' select-window -t $pane.window ';' select-pane -t $pane.pane
      ])}
    }
  } else { [] })
  $panes | append {
    label: (if $inside { '＋ 在目前目錄開新視窗' } else { '＋ 在目前目錄建立工作區' })
    command: (menu command tmux [(if $inside { 'new-window' } else { 'new-session' }) -c $env.PWD])
  }
}

def "menu parent" [action: string] {
  match $action {
    remove_favorite | templates => { 'favorites' }
    drafts | manage | bash => { 'command_tools' }
    frequent => { 'directories' }
    project_recent | project_nur | project_just | project_make => { 'project' }
    files_browser | files_project => { 'files' }
    git_files | git_branches => { 'git' }
    _ => { 'main' }
  }
}
