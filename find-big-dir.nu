#!/usr/bin/env nu

# GNU du: allocated bytes for immediate subdirectories, including hidden ones.
# Do not cross filesystems within each directory, follow symlinks, or use sudo.
def main [path: path = "."] {
    let root = ($path | path expand)
    ls -a $root
    | where type == dir
    | each {|entry|
        let result = (^du --summarize --one-file-system --block-size=1 -- $entry.name | complete)
        if $result.exit_code == 0 {
            let bytes = ($result.stdout | split row (char tab) | first | into int)
            {name: $entry.name, size: ($bytes | into filesize), error: null}
        } else {
            {name: $entry.name, size: null, error: ($result.stderr | str trim)}
        }
    }
    | sort-by size --reverse
}
