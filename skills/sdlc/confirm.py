import subprocess
import sys


def confirm(settings, rule, directory, command):
    try:
        result = subprocess.run(
            [
                "/usr/bin/osascript",
                "-",
                settings,
                rule,
                directory,
                command,
            ],
            input="""on run argv
    set promptText to "Repository rule: " & item 2 of argv & linefeed & ¬
        "Settings: " & item 1 of argv & linefeed & ¬
        "Directory: " & item 3 of argv & linefeed & linefeed & item 4 of argv
    set answer to display dialog promptText with title "SDLC Factory command approval" ¬
        buttons {"Deny", "Run Once"} default button "Deny" cancel button "Deny" giving up after 90
    if gave up of answer then return "Deny"
    return button returned of answer
end run
""",
            text=True,
            stdout=subprocess.PIPE,
            timeout=95,
            check=False,
        )
    except (OSError, ValueError, subprocess.TimeoutExpired):
        return False
    return result.returncode == 0 and result.stdout.strip() == "Run Once"


if __name__ == "__main__":
    sys.exit(0 if confirm(*sys.argv[1:]) else 1)
