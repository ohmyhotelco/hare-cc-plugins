#!/usr/bin/env bash
# Answers what the module setting needs to know about a multi-module Gradle build, read from its
# settings and build files without running Gradle (docs/decisions.md Decisions 10 and 13).
#
# Usage: gradle-projects.sh <query> [--staged]      run from the Gradle root
#   list             every included project: "<path> <directory>", one per line
#   dir <:path>      the directory of one project, relative to the Gradle root
#   closure <:path>  the directories of the project and of every project it depends on, transitively
#   included-builds  the directory of every includeBuild(...), nested ones too
#   --staged         read the files from the git index instead of the working tree
#
# Exit 0: the answer is on stdout. Exit 1: the project is unknown or its directory cannot be
# resolved, or the call is wrong. Exit 3: the files hold something this script cannot read as a fixed
# list (the reason is on stderr); a caller that hashes must then take every subproject.
#
# It reads text, so it accepts only what it can be sure of: a string literal names a project, any
# other argument does not. Runs on bash 3.2 and any POSIX awk.
set -euo pipefail
MODE=working; ARGS=()
for a in "$@"; do case "$a" in --staged) MODE=staged ;; *) ARGS+=("$a") ;; esac; done
QUERY=${ARGS[0]:-}; TARGET=${ARGS[1]:-}
die() { echo "gradle-projects: $1" >&2; exit 1; }
unsure() { echo "gradle-projects: $1" >&2; exit 3; }

read_file() {   # $1 = path relative to the Gradle root; prints nothing when the file is absent
    if [ "$MODE" = staged ]; then git show ":./$1" 2>/dev/null || true
    elif [ -f "$1" ]; then cat -- "$1"; fi
}
first_file() {  # the first of the arguments that exists
    local f
    for f in "$@"; do
        if [ "$MODE" = staged ]; then git cat-file -e ":./$f" 2>/dev/null && { echo "$f"; return 0; }
        elif [ -f "$f" ]; then echo "$f"; return 0; fi
    done
    return 0
}

# One token per line: "W <word>", "S <string literal>", "D" (a string with interpolation), "P <char>".
# Comments are dropped. "X" is printed when a string, a comment or a bracket is still open at the end.
tokens() {
    tr -d '\r' | awk '
    { text = text $0 "\n" }
    END {
        n = length(text); i = 1; depth = 0; bad = 0
        while (i <= n) {
            c = substr(text, i, 1); two = substr(text, i, 2)
            if (c ~ /[ \t\n]/) { i++; continue }
            if (two == "//") { while (i <= n && substr(text, i, 1) != "\n") i++; continue }
            if (two == "/*") {
                i += 2; while (i <= n && substr(text, i, 2) != "*/") i++
                if (i > n) bad = 1
                i += 2; continue
            }
            if (c == "\"" || c == "\047") {
                q = c; if (substr(text, i, 3) == c c c) q = c c c
                i += length(q); s = ""; dyn = 0; closed = 0
                while (i <= n) {
                    if (substr(text, i, length(q)) == q) { i += length(q); closed = 1; break }
                    d = substr(text, i, 1)
                    if (d == "\\") { s = s substr(text, i, 2); i += 2; continue }
                    if (d == "\n" && length(q) == 1) break
                    if (d == "$" && c == "\"") {
                        dyn = 1
                        if (substr(text, i + 1, 1) == "{") {
                            i += 2; b = 1
                            while (i <= n && b > 0) { e = substr(text, i, 1); if (e == "{") b++; if (e == "}") b--; i++ }
                            continue
                        }
                    }
                    s = s d; i++
                }
                if (!closed) bad = 1
                gsub(/\n/, " ", s)
                if (dyn) print "D"; else print "S " s
                continue
            }
            if (c ~ /[A-Za-z_]/) {
                w = ""
                while (i <= n && (d = substr(text, i, 1)) ~ /[A-Za-z0-9_]/) { w = w d; i++ }
                print "W " w; continue
            }
            if (c ~ /[({[]/) depth++
            if (c ~ /[])}]/) depth--
            if (depth < 0) bad = 1
            print "P " c; i++
        }
        if (bad || depth != 0) print "X"
    }'
}

# The settings file as facts: "include <path>", "relocate <path> <dir>", "build <dir>", and
# "unsure <what>" for an entry whose value is not a literal.
settings_facts() {
    tokens | awk '
    { t[NR] = $0 }
    END {
        for (i = 1; i <= NR; i++) {
            if (t[i] == "X") { print "unsure unbalanced settings file"; continue }
            if (t[i-1] == "P .") continue
            if (t[i] == "W include") {
                j = i + 1; if (t[j] == "P (") j++
                if (t[j] == "W listOf" || t[j] == "W arrayOf") j += 2
                if (t[j] == "P [") j++
                if (t[j] !~ /^S /) { print "unsure include"; continue }
                while (t[j] ~ /^S /) { print "include " substr(t[j], 3); j++; if (t[j] == "P ,") j++; else break }
                if (t[j] == "D" || (t[j-1] == "P ," && t[j] ~ /^W /)) print "unsure include"
            }
            if (t[i] == "W includeBuild") {
                j = i + 1; if (t[j] == "P (") j++
                if (t[j] ~ /^S / && t[j+1] != "P +") print "build " substr(t[j], 3); else print "unsure includeBuild"
            }
            if (t[i] == "W project" && t[i+1] == "P (" && t[i+2] ~ /^S / && t[i+3] == "P )" && t[i+4] == "P ." && t[i+5] == "W projectDir" && t[i+6] == "P =") {
                p = substr(t[i+2], 3); j = i + 7; d = ""
                if (t[j] == "W file" && t[j+1] == "P (" && t[j+2] ~ /^S / && t[j+3] == "P )") d = substr(t[j+2], 3)
                if (t[j] == "W new") j++
                if (t[j] == "W File" && t[j+1] == "P (" && (t[j+2] == "W settingsDir" || t[j+2] == "W rootDir") && t[j+3] == "P ," && t[j+4] ~ /^S / && t[j+5] == "P )") d = substr(t[j+4], 3)
                if (d == "") d = "?"
                print "relocate " p " " d
            }
        }
    }'
}

# A build file as facts: "dep <owner> <path>" and "unsure <what>". The owner is "." for the file own
# project. With root=1 the file is the root build file: a reference inside `project(":x") { ... }`
# belongs to :x, and a reference anywhere else may apply to any project, so it is "unsure".
build_facts() {   # $1 = 1 for the root build file
    tokens | awk -v root="$1" '
    { t[NR] = $0 }
    END {
        depth = 0; owner = ""; ownerDepth = -1
        for (i = 1; i <= NR; i++) {
            if (t[i] == "X") { print "unsure unbalanced build file"; continue }
            if (t[i] == "P {") depth++
            if (t[i] == "P }") { depth--; if (owner != "" && depth <= ownerDepth) { owner = ""; ownerDepth = -1 } }
            if (t[i] == "W projects" && t[i+1] == "P .") { print "unsure projects accessor"; continue }
            if (t[i] != "W project" && t[i] != "W findProject" && t[i] != "W evaluationDependsOn") continue
            j = i + 1
            if (t[j] == "P (") j++
            else if (t[j] !~ /^S / && t[j] != "D") continue          # `project.name`, a parameter, ...
            if (t[j] !~ /^S / || (t[j+1] != "P )" && t[j+1] != "P ," && j != i + 1)) { print "unsure project reference"; continue }
            p = substr(t[j], 3)
            if (root && owner == "" && depth == 0 && t[i] == "W project" && t[i-1] != "P ." && t[j+1] == "P )" && t[j+2] == "P {") { owner = p; ownerDepth = depth; continue }
            if (!root) print "dep . " p
            else if (owner != "") print "dep " owner " " p
            else print "unsure root project reference"
        }
    }'
}

norm_dir() {    # a/./b/../c -> a/c; a path that leaves the Gradle root keeps its leading ../
    printf '%s\n' "$1" | awk '{
        if (substr($0, 1, 1) == "/" || $0 ~ /^[A-Za-z]:/) { print; next }
        n = split($0, s, "/"); k = 0
        for (i = 1; i <= n; i++) {
            if (s[i] == "" || s[i] == ".") continue
            if (s[i] == ".." && k > 0 && o[k] != "..") { k--; continue }
            o[++k] = s[i]
        }
        r = ""; for (i = 1; i <= k; i++) r = r (i > 1 ? "/" : "") o[i]
        print (r == "" ? "." : r) }'
}
colon() { case "$1" in :*) printf '%s' "$1" ;; *) printf ':%s' "$1" ;; esac; }

SETTINGS=$(first_file settings.gradle settings.gradle.kts)
FACTS=""; [ -n "$SETTINGS" ] && FACTS=$(read_file "$SETTINGS" | settings_facts)

# "<path> <dir>" for every included project and its parents; "?" when the directory is not readable
project_list() {
    printf '%s\n' "$FACTS" | awk '
    $1 == "include"  { p = substr($0, 9); if (substr(p, 1, 1) != ":") p = ":" p
                       n = split(substr(p, 2), s, ":"); q = ""; d = ""
                       for (i = 1; i <= n; i++) { q = q ":" s[i]; d = d (i > 1 ? "/" : "") s[i]; if (!(q in dir)) { dir[q] = d; order[++k] = q } } }
    $1 == "relocate" { p = $2; if (substr(p, 1, 1) != ":") p = ":" p; moved[p] = substr($0, length($1 $2) + 3) }
    END { for (i = 1; i <= k; i++) { q = order[i]; d = (q in moved) ? moved[q] : dir[q]
              # a relocated parent moves its children too
              if (!(q in moved)) { u = q; while (match(u, /:[^:]*$/) && RSTART > 1) { u = substr(u, 1, RSTART - 1); if (u in moved) { d = (moved[u] == "?") ? "?" : moved[u] "/" substr(dir[q], length(dir[u]) + 2); break } } }
              print q " " d } }'
}
PROJECTS=$(project_list)
dir_of() {      # $1 = :path; prints its directory, or fails
    local d; d=$(printf '%s\n' "$PROJECTS" | awk -v p="$1" '$1 == p { print substr($0, length($1) + 2); exit }')
    [ -n "$d" ] && [ "$d" != "?" ] || return 1
    norm_dir "$d"
}

included_builds() {   # nested included builds are resolved from the directory that includes them
    local queue=("") seen="|" base f d facts q=0
    while [ $q -lt ${#queue[@]} ]; do
        base=${queue[$q]}; q=$((q + 1))
        f=$(first_file "${base:+$base/}settings.gradle" "${base:+$base/}settings.gradle.kts"); [ -n "$f" ] || continue
        facts=$(read_file "$f" | settings_facts)
        case "$facts" in *"unsure includeBuild"*) unsure "includeBuild in $f is not a string literal" ;; esac
        while IFS= read -r d; do
            [ -n "$d" ] || continue
            case "$d" in /*|[A-Za-z]:*) ;; *) d=$(norm_dir "${base:+$base/}$d") ;; esac
            [ "$d" = . ] && continue                 # a build that includes itself is already covered
            case "$seen" in *"|$d|"*) continue ;; esac
            seen="$seen$d|"; echo "$d"
            case "$d" in /*|../*|..|[A-Za-z]:*) ;; *) queue+=("$d") ;; esac
        done < <(printf '%s\n' "$facts" | sed -n 's/^build //p')
    done
}

closure() {
    local start; start=$(colon "$TARGET")
    local rootfile rootfacts="" queue=("$start") seen="|$start|" q=0 p d f facts dep
    rootfile=$(first_file build.gradle build.gradle.kts)
    [ -n "$rootfile" ] && rootfacts=$(read_file "$rootfile" | build_facts 1)
    case "$rootfacts" in *unsure*) unsure "$rootfile: $(printf '%s\n' "$rootfacts" | sed -n 's/^unsure //p' | head -1)" ;; esac
    while [ $q -lt ${#queue[@]} ]; do
        p=${queue[$q]}; q=$((q + 1))
        d=$(dir_of "$p") || { [ "$p" = "$start" ] && die "project $p is not included by settings, or its directory cannot be resolved"
                              unsure "project $p is referenced but settings does not include it, or its directory cannot be resolved"; }
        echo "$d"
        f=$(first_file "$d/build.gradle" "$d/build.gradle.kts"); facts=""
        [ -n "$f" ] && facts=$(read_file "$f" | build_facts 0)
        case "$facts" in *unsure*) unsure "$f: $(printf '%s\n' "$facts" | sed -n 's/^unsure //p' | head -1)" ;; esac
        while IFS= read -r dep; do
            [ -n "$dep" ] || continue
            dep=$(colon "$dep"); [ "$dep" = : ] && unsure "$p depends on the root project"
            case "$seen" in *"|$dep|"*) ;; *) seen="$seen$dep|"; queue+=("$dep") ;; esac
        done < <(printf '%s\n' "$facts" | sed -n 's/^dep \. //p'
                 printf '%s\n' "$rootfacts" | awk -v p="$p" '$1 == "dep" { o = $2; if (substr(o, 1, 1) != ":") o = ":" o; if (o == p) print substr($0, length($1 $2) + 3) }')
    done
}

[ -n "$SETTINGS" ] || [ "$QUERY" = included-builds ] || die "no settings.gradle(.kts) here: this is not a multi-module build"
case "$QUERY" in
    list) printf '%s\n' "$PROJECTS" ;;
    dir) case "$TARGET" in ""|:) die "a project path is needed, such as :orders-api" ;; esac
         dir_of "$(colon "$TARGET")" || die "project $(colon "$TARGET") is not included by settings, or its directory cannot be resolved" ;;
    closure) case "$TARGET" in ""|:) die "a project path is needed, such as :orders-api" ;; esac
         out=$(closure) || exit $?; printf '%s\n' "$out" ;;
    included-builds) out=$(included_builds) || exit $?; [ -z "$out" ] || printf '%s\n' "$out" ;;
    *) die "unknown query '$QUERY' (list, dir, closure, included-builds)" ;;
esac
