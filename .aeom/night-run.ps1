$ErrorActionPreference = 'Continue'
Set-Location 'D:\aeom projects'
$log = 'D:\aeom projects\days-since\.aeom\night-run-20261201.log'
"=== start $(Get-Date -Format o) ===" | Out-File $log -Encoding utf8
Get-Content 'D:\aeom projects\days-since\.aeom\NIGHT-HANDOFF-PROMPT.md' -Raw -Encoding utf8 |
  & 'C:\Users\lette\.local\bin\claude.exe' -p --dangerously-skip-permissions --model sonnet 2>&1 |
  Out-File $log -Append -Encoding utf8
"=== end $(Get-Date -Format o) ===" | Out-File $log -Append -Encoding utf8
