on run argv
    set targetFolder to POSIX file (item 1 of argv) as alias
    tell application "Finder"
        set matchedWindow to missing value
        set matchCount to 0
        repeat with windowNumber from 1 to count of Finder windows
            try
                set candidate to Finder window windowNumber
                set candidateTarget to get target of candidate
                if (candidateTarget as text) is (targetFolder as text) then
                    set matchedWindow to candidate
                    set shows icon preview of icon view options of candidate to false
                    set shows icon preview of list view options of candidate to false
                    set shows icon preview of column view options of candidate to false
                    set matchCount to matchCount + 1
                end if
            end try
        end repeat
        if matchedWindow is missing value then set matchedWindow to make new Finder window to targetFolder
        set shows icon preview of icon view options of matchedWindow to false
        set shows icon preview of list view options of matchedWindow to false
        set shows icon preview of column view options of matchedWindow to false
        -- Finder's update command can clear custom icon flags on this Mac.
        -- Let the display refresh normally after changing the view options.
        set index of matchedWindow to 1
        activate
        return "Folder icon previews: " & (shows icon preview of list view options of matchedWindow as text) & "; existing windows refreshed: " & matchCount
    end tell
end run
