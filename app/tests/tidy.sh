# macOS keeps settings and caches for every program that runs. These only ran as tests, and their names are ours alone.
for p in archer-dictation-test archer-dictation-layer; do
  defaults delete $p > /dev/null 2>&1; rm -rf ~/Library/Preferences/$p.plist ~/Library/Caches/$p ~/Library/HTTPStorages/$p
done
