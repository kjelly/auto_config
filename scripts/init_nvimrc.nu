#!/usr/bin/env nu

def download-tree [remote_path: string, local_dir: path] {
  mkdir $local_dir
  let items = (http get $"https://api.github.com/repos/kjelly/auto_config/contents/($remote_path)")

  $items | where type == "file" | par-each -t 2 {|it|
    http get --raw $it.download_url | save -f ($local_dir | path join $it.name)
  }

  $items | where type == "dir" | each {|it|
    download-tree $it.path ($local_dir | path join $it.name)
  }
}

def main [] {
  let nvim_dir = ($env.HOME | path join '.config' 'nvim')
  mkdir $nvim_dir

  let raw_base = "https://raw.githubusercontent.com/kjelly/auto_config/master/roles/vim/files"
  for file in ["init.lua", "nvim.vim", "lazy-lock.json", ".stylua.toml"] {
    http get --raw $"($raw_base)/($file)" | save -f ($nvim_dir | path join $file)
  }

  # Download complete directory trees (lua, lsp, colors, tests)
  download-tree "roles/vim/files/lua" ($nvim_dir | path join 'lua')
  download-tree "roles/vim/files/lsp" ($nvim_dir | path join 'lsp')
  download-tree "roles/vim/files/colors" ($nvim_dir | path join 'colors')

  let legacy_init = ($nvim_dir | path join 'init.vim')
  if ($legacy_init | path exists) {
    rm -f $legacy_init
  }
}
