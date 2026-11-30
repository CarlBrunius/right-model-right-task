# The relay's dialog (spec 6.6): a Windows Forms Yes/No box that the relay shows Carl when the run needs a
# decision. The title and the text come from the environment (RELAY_DIALOG_TITLE, RELAY_DIALOG_TEXT, set by
# relay/R/dialog.R ask_carl()); nothing else reaches the box. Exit 0 on Yes, 1 on anything else (No, a cancel or
# an error). Run with: powershell -NoProfile -File ask_carl.ps1.
#
# ASCII only: Windows PowerShell 5.1 reads a file without a BOM in the ANSI code page, so a non-ASCII byte would
# show as a garbled character or break the parse.
Add-Type -AssemblyName System.Windows.Forms
$title = [string][Environment]::GetEnvironmentVariable('RELAY_DIALOG_TITLE')
$text = [string][Environment]::GetEnvironmentVariable('RELAY_DIALOG_TEXT')
if (-not $title) { $title = 'llm-relay' }
if (-not $text) { exit 1 }   # fail closed: with no text there is no question to answer (ask_carl refuses it too)
$buttons = [System.Windows.Forms.MessageBoxButtons]::YesNo
$icon = [System.Windows.Forms.MessageBoxIcon]::Warning
$default = [System.Windows.Forms.MessageBoxDefaultButton]::Button2
$options = [System.Windows.Forms.MessageBoxOptions]::DefaultDesktopOnly
$result = [System.Windows.Forms.MessageBox]::Show($text, $title, $buttons, $icon, $default, $options)
if ($result -eq [System.Windows.Forms.DialogResult]::Yes) { exit 0 } else { exit 1 }
