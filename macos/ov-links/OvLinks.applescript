-- Receives ov:// links from macOS and passes them to ov-url, which opens them in nvim.
on open location theURL
	do shell script "$HOME/.local/bin/ov-url " & quoted form of theURL & " >> $HOME/Library/Logs/ov-links.log 2>&1 &"
end open location

on run
end run
