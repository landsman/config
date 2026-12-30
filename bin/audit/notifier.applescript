-- The app behind notify.sh's notifications: macOS shows the icon of the app that
-- sent one, and starts that app when it is clicked. Started with a text it
-- notifies; started without, by that click, it opens Homebrew.
on run
	set message to system attribute "AUDIT_TEXT"
	if message is "" then
		do shell script "open -a Homebrew"
	else
		display notification message with title (system attribute "AUDIT_TITLE")
		delay 2 -- quitting at once can drop it
	end if
end run
