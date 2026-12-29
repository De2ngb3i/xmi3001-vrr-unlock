# SPDX-License-Identifier: MIT
# No warranty. WRITES monitor firmware - use at your own risk. See LICENSE.
#
# rollback.ps1 - restores the original XMI3001 firmware from your own dump.
# The dump must be the supported original (sha256 01727fa3...0463f7); it is verified by write-flash.ps1
# together with the image length before anything is written.
#
# usage:
#   powershell -ExecutionPolicy Bypass -File tools\rollback.ps1
#   powershell -ExecutionPolicy Bypass -File tools\rollback.ps1 -Dump .\xmi3001-flash-dump1.bin -Mask 0x100 -Yes
param(
    [string]$Dump = (Join-Path (Get-Location) 'xmi3001-flash-dump1.bin'),
    [string]$Mask = 'auto',
    [switch]$Yes
)
$ErrorActionPreference = 'Stop'
& (Join-Path $PSScriptRoot 'write-flash.ps1') -Image $Dump -Mask $Mask -Yes:$Yes
