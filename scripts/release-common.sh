# Shared by release.sh and publish.sh; source it, don't run it.

fail() { echo "Error: $*" >&2; exit 1; }

# Prints the version in an appcast read from stdin.
feed_version() { sed -n 's:.*<sparkle\:version>\(.*\)</sparkle\:version>.*:\1:p' | head -1; }

# Compares dotted versions numerically, part by part, as Sparkle does. Leading zeros are ignored.
version_gt() {
  local IFS=. i a b
  read -ra a <<< "$1"
  read -ra b <<< "$2"
  for ((i = 0; i < ${#a[@]} || i < ${#b[@]}; i++)); do
    (( 10#${a[i]:-0} > 10#${b[i]:-0} )) && return 0
    (( 10#${a[i]:-0} < 10#${b[i]:-0} )) && return 1
  done
  return 1
}
