# ATLAS V2: remote compilation and static inspection only. Never executes candidate.
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_OS -ne 'Windows') { throw 'Authorized Windows Actions runner required; local build refused.' }
$root = (Get-Location).Path
$audit = Join-Path $root 'audit'
New-Item -ItemType Directory -Path $audit | Out-Null
Start-Transcript -Path "$audit/build-transcript.txt"
function Checked([string]$Program,[string[]]$Arguments) {
    Write-Host ($Program+' '+($Arguments -join ' '))
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Program failed: $LASTEXITCODE" }
}
function Reset-BuildDirectory([string]$Name) {
    if ($Name -notin @('build','libuv-build','deps-stage')) { throw 'Unexpected clean target' }
    $target = [IO.Path]::GetFullPath((Join-Path $root $Name))
    if ((Split-Path $target -Parent) -ne $root) { throw 'Clean target outside runner workspace' }
    if (Test-Path -LiteralPath $target) { Remove-Item -LiteralPath $target -Recurse -Force }
}
try {
    $sourceSha = 'be97bc8f864fdd94b1c336c8ee62136578f0b080'
    $uvSha = 'cb0d6dd2128d5a95bd242c6cc982a24fe608fa93da57b6b4ec763b0018c53e64'
    $patch = Join-Path $root 'recipe/atlas-v2.patch'
    if ((Get-FileHash $patch).Hash -ne '364DD675A28A513BF85C03F87F4323EB4D3D9295D21FE1F880018A1FC6564FB8') { throw 'Patch hash mismatch' }
    @{Source=$sourceSha;Recipe=$env:GITHUB_SHA;Run=$env:GITHUB_RUN_ID;ImageOS=$env:ImageOS;ImageVersion=$env:ImageVersion;Status='NOT APPROVED FOR OPERATION';AuthorizedDestinations=@();Libuv='1.53.0';LibuvSHA256=$uvSha} | ConvertTo-Json -Depth 5 | Set-Content "$audit/provenance.json"
    $verification = Invoke-RestMethod "https://api.github.com/repos/xmrig/xmrig/commits/$sourceSha"
    $verification | ConvertTo-Json -Depth 30 | Set-Content "$audit/github-source-verification.json"
    if ($verification.sha -ne $sourceSha -or -not $verification.commit.verification.verified) { throw 'Source verification not confirmed by GitHub' }
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
    $vs = & $vswhere -version '[17.0,18.0)' -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    if (-not $vs) { throw 'VS2022 x64 C++ unavailable' }
    $vcvars = Join-Path $vs 'VC/Auxiliary/Build/vcvars64.bat'
    @('@echo off',"call `"$vcvars`" >nul",'if errorlevel 1 exit /b 1','set') | Set-Content "$root/load-vcvars.cmd" -Encoding ascii
    $lines = & cmd.exe /d /c "$root/load-vcvars.cmd"
    if ($LASTEXITCODE) { throw 'vcvars64 failed' }
    foreach ($line in $lines) { if ($line -match '^([^=]+)=(.*)$') { [Environment]::SetEnvironmentVariable($Matches[1],$Matches[2],'Process') } }
    & cl /Bv 2>&1 | Out-Host
    Checked cmake @('--version')
    Checked ninja @('--version')
    Checked git @('--version')
    $tools = foreach ($name in @('cl','link','ml64','mt','dumpbin','cmake','ninja','git')) {
        $file = (Get-Command $name -CommandType Application | Select-Object -First 1).Source
        [pscustomobject]@{Name=$name;Path=$file;SHA256=(Get-FileHash $file).Hash;Version=(Get-Item $file).VersionInfo.FileVersion}
    }
    $tools | ConvertTo-Json | Set-Content "$audit/toolchain.json"
    Checked git @('init','source')
    Checked git @('-C','source','config','core.autocrlf','false')
    Checked git @('-C','source','remote','add','origin','https://github.com/xmrig/xmrig.git')
    Checked git @('-C','source','fetch','--depth','1','origin',$sourceSha)
    Checked git @('-C','source','sparse-checkout','init','--no-cone')
    Checked git @('-C','source','sparse-checkout','set','/*','!/bin/')
    Checked git @('-C','source','checkout','--detach','FETCH_HEAD')
    if ((& git -C source rev-parse HEAD) -ne $sourceSha) { throw 'Wrong source commit' }
    Checked git @('-C','source','fsck','--full')
    Checked git @('-C','source','apply','--check',$patch)
    Checked git @('-C','source','apply',$patch)
    Checked git @('-C','source','diff','--exit-code','--','src/crypto/randomx','src/crypto/rx')
    & git -C source diff --stat | Set-Content "$audit/source-diff-stat.txt"
    Copy-Item $patch "$audit/atlas-v2.patch"
    Copy-Item recipe/build-v2.ps1 "$audit/build-v2.ps1"
    $uvArchive = Join-Path $audit 'libuv-v1.53.0.tar.gz'
    Invoke-WebRequest 'https://dist.libuv.org/dist/v1.53.0/libuv-v1.53.0.tar.gz' -OutFile $uvArchive
    if ((Get-FileHash $uvArchive).Hash -ne $uvSha) { throw 'libuv checksum mismatch' }
    Checked cmake @('-E','tar','xzf',$uvArchive)
    $repro = @()
    for ($pass=1; $pass -le 2; $pass++) {
        foreach ($name in @('build','libuv-build','deps-stage')) { Reset-BuildDirectory $name }
        $stage = Join-Path $root 'deps-stage'
        Checked cmake @('-S','libuv-v1.53.0','-B','libuv-build','-G','Ninja','-DCMAKE_BUILD_TYPE=Release','-DCMAKE_C_COMPILER=cl',"-DCMAKE_INSTALL_PREFIX=$stage",'-DCMAKE_INSTALL_LIBDIR=lib','-DCMAKE_POLICY_DEFAULT_CMP0091=NEW','-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded','-DLIBUV_BUILD_SHARED=OFF','-DLIBUV_BUILD_TESTS=OFF','-DLIBUV_BUILD_BENCH=OFF')
        Checked cmake @('--build','libuv-build','--target','install','--parallel','2')
        if ((Test-Path "$stage/lib/uv_a.lib") -and -not (Test-Path "$stage/lib/uv.lib")) { Copy-Item "$stage/lib/uv_a.lib" "$stage/lib/uv.lib" }
        $flags = @('-S','source','-B','build','-G','Ninja','-DCMAKE_BUILD_TYPE=Release','-DCMAKE_C_COMPILER=cl','-DCMAKE_CXX_COMPILER=cl',"-DXMRIG_DEPS=$stage",'-DWITH_RANDOMX=ON','-DWITH_BENCHMARK=ON','-DWITH_MSR=OFF','-DWITH_HTTP=OFF','-DWITH_TLS=OFF','-DWITH_HWLOC=OFF','-DWITH_ENV_VARS=OFF','-DWITH_EMBEDDED_CONFIG=OFF','-DWITH_OPENCL=OFF','-DWITH_CUDA=OFF','-DWITH_NVML=OFF','-DWITH_ADL=OFF','-DWITH_DMI=OFF','-DWITH_AVX2=OFF','-DWITH_VAES=OFF','-DWITH_SSE4_1=OFF','-DWITH_KAWPOW=OFF','-DWITH_GHOSTRIDER=OFF','-DWITH_CN_LITE=OFF','-DWITH_CN_HEAVY=OFF','-DWITH_CN_PICO=OFF','-DWITH_CN_FEMTO=OFF','-DWITH_SECURE_JIT=ON','-DCMAKE_EXPORT_COMPILE_COMMANDS=ON','-DCMAKE_EXE_LINKER_FLAGS=/MAP /INCREMENTAL:NO /Brepro')
        Checked cmake $flags
        $cache = Get-Content build/CMakeCache.txt -Raw
        foreach ($off in @('MSR','HTTP','TLS','HWLOC','ENV_VARS','OPENCL','CUDA','DMI')) { if ($cache -notmatch "(?m)^WITH_${off}:BOOL=OFF\r?$") { throw "Option $off not OFF" } }
        if ($cache -notmatch '(?m)^WITH_RANDOMX:BOOL=ON\r?$') { throw 'RandomX not enabled' }
        $commandsText = Get-Content build/compile_commands.json -Raw
        if ($commandsText -match 'XMRIG_FEATURE_(MSR|HTTP|TLS|HWLOC|ENV)|XMRIG_FIX_RYZEN|[/\\]RxMsr\.cpp|[/\\]Msr[^/\\]*\.cpp|march=native') { throw 'Excluded feature in graph' }
        $units = $commandsText | ConvertFrom-Json
        $sinkScan = foreach ($unit in $units) {
            if ($unit.command -match '(?i)/arch:AVX' -and [IO.Path]::GetFileName($unit.file) -notin @('argon2-avx2.c','argon2-avx512f.c')) { throw 'AVX in baseline unit' }
            $text = Get-Content -LiteralPath $unit.file -Raw
            if ($text -match '\buv_(tcp_connect|getaddrinfo|udp_send|udp_try_send|tcp_bind|listen)\s*\(') { throw "Network sink in compiled application unit: $($unit.file)" }
            [pscustomobject]@{File=$unit.file;SHA256=(Get-FileHash $unit.file).Hash}
        }
        Checked cmake @('--build','build','--parallel','2','--verbose')
        $passDir = Join-Path $audit "build$pass"
        New-Item -ItemType Directory -Path $passDir | Out-Null
        # WITH_TLS=OFF makes upstream name the target xmrig-notls.
        Copy-Item build/xmrig-notls.exe "$passDir/xmrig.exe"
        Copy-Item build/xmrig-notls.map "$passDir/xmrig.map"
        Copy-Item build/CMakeCache.txt,build/compile_commands.json "$passDir/"
        Copy-Item libuv-build/CMakeCache.txt "$passDir/libuv-CMakeCache.txt"
        Get-ChildItem "$stage/lib" -Filter '*.lib' | ForEach-Object { Copy-Item $_.FullName "$passDir/" }
        $sinkScan | ConvertTo-Json | Set-Content "$passDir/application-source-hashes.json"
        & dumpbin /headers /imports "$passDir/xmrig.exe" | Set-Content "$passDir/pe-inspection.txt"
        if ($LASTEXITCODE) { throw 'PE inspection failed' }
        $pe = Get-Content "$passDir/pe-inspection.txt" -Raw
        if ($pe -notmatch '8664 machine \(x64\)' -or $pe -match '(?i)LsaAddAccountRights|LsaOpenPolicy|AdjustTokenPrivileges|LookupPrivilegeValue|CreateService[AW]|OpenSCManager[AW]|StartService[AW]') { throw 'Privilege/service capability or wrong architecture in PE' }
        $bytes = [IO.File]::ReadAllBytes("$passDir/xmrig.exe")
        if (([Text.Encoding]::ASCII.GetString($bytes)+[Text.Encoding]::Unicode.GetString($bytes)) -match '(?i)WinRing0|donate\.v2\.xmrig\.com|donate\.ssl\.xmrig\.com|api\.xmrig\.com') { throw 'Driver or upstream communication endpoint retained in candidate' }
        Checked mt @('-nologo',"-inputresource:$passDir/xmrig.exe;#1","-out:$passDir/manifest.xml")
        if ((Get-Content "$passDir/manifest.xml" -Raw) -notmatch 'level=["'']asInvoker["'']') { throw 'Manifest not asInvoker' }
        $repro += [pscustomobject]@{Pass=$pass;ExeSHA256=(Get-FileHash "$passDir/xmrig.exe").Hash;Bytes=$bytes.Length;LibraryHashes=@(Get-ChildItem "$passDir/*.lib" | ForEach-Object {@{Name=$_.Name;SHA256=(Get-FileHash $_.FullName).Hash}})}
    }
    $repro | ConvertTo-Json -Depth 6 | Set-Content "$audit/reproducibility.json"
    if ($repro[0].ExeSHA256 -ne $repro[1].ExeSHA256) { throw 'Clean rebuild executables differ; reproducibility unresolved' }
    # Compile a fixed-vector lab harness; never run it on this runner.
    $hook = (Join-Path $root 'recipe/vector-hook.cmake').Replace('\','/')
    $harness = (Join-Path $root 'recipe/VectorHarness.cpp').Replace('\','/')
    Checked cmake @('-S','source','-B','build',"-DCMAKE_PROJECT_xmrig_INCLUDE=$hook","-DATLAS_VECTOR_HARNESS=$harness")
    Checked cmake @('--build','build','--target','atlas-vectors','--parallel','2')
    New-Item -ItemType Directory -Path "$audit/lab-harness" | Out-Null
    Copy-Item build/atlas-vectors.exe "$audit/lab-harness/"
    Copy-Item $harness,$hook "$audit/lab-harness/"
    & dumpbin /headers /imports build/atlas-vectors.exe | Set-Content "$audit/lab-harness/pe-inspection.txt"
    if ($LASTEXITCODE) { throw 'Harness inspection failed' }
    if ((Get-Content "$audit/lab-harness/pe-inspection.txt" -Raw) -match '(?i)LsaAddAccountRights|AdjustTokenPrivileges|CreateService[AW]|OpenSCManager[AW]') { throw 'Privilege mechanism in harness' }
    $candidate = Join-Path $audit 'candidate'
    New-Item -ItemType Directory -Path $candidate | Out-Null
    Copy-Item "$audit/build2/xmrig.exe" "$candidate/xmrig.exe"
    Copy-Item source/LICENSE "$candidate/LICENSE-XMRIG"
    Copy-Item source/README.md "$candidate/UPSTREAM-README.md"
    Copy-Item source/ATLAS-CHANGES.txt "$candidate/"
    'NAO APROVADO PARA OPERACAO. Static candidate only. No authorized operational destinations. Dynamic tests, hardware compatibility and independent audit pending.' | Set-Content "$candidate/STATUS.txt"
    # Archive actual modified files, not git archive HEAD (which would omit changes).
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::Open("$audit/SOURCE-V2.zip",[IO.Compression.ZipArchiveMode]::Create)
    try {
        $files = @(& git -C source ls-files) + @('ATLAS-CHANGES.txt')
        foreach ($file in ($files | Sort-Object -Unique)) {
            if ($file.StartsWith('bin/')) { continue }
            [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip,(Join-Path "$root/source" $file),$file,[IO.Compression.CompressionLevel]::Optimal) | Out-Null
        }
    } finally { $zip.Dispose() }
    Copy-Item libuv-v1.53.0/LICENSE "$audit/LICENSE-libuv"
    Get-ChildItem $audit -Recurse -File | Where-Object { $_.Extension -eq '.sys' -or $_.Name -match '(?i)winring' } | ForEach-Object { throw 'Driver in output' }
    Get-ChildItem $audit -Recurse -File | Where-Object { $_.Name -notin @('build-transcript.txt','FILES-SHA256.csv') } | Sort-Object FullName | ForEach-Object {
        [pscustomobject]@{Path=[IO.Path]::GetRelativePath($audit,$_.FullName);SHA256=(Get-FileHash $_.FullName).Hash;Bytes=$_.Length}
    } | Export-Csv "$audit/FILES-SHA256.csv" -NoTypeInformation
    # No candidate invocation, not even --version. No mining or benchmark on GitHub.
} finally { Stop-Transcript }
