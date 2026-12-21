# Execute only on the authorized disposable GitHub runner. Never invokes xmrig.exe.
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_OS -ne 'Windows') { throw 'Exige runner Windows do Actions; execução local recusada.' }
$root = (Get-Location).Path
$audit = Join-Path $root 'audit'
New-Item -ItemType Directory -Path $audit | Out-Null
Start-Transcript -Path (Join-Path $audit 'build-transcript.txt')
function Invoke-Checked([string]$Program, [string[]]$Arguments) {
    Write-Host ($Program + ' ' + ($Arguments -join ' '))
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Program failed: $LASTEXITCODE" }
}
function Fetch-Exact([string]$Name,[string]$Url,[string]$Sha,[switch]$ExcludeBin) {
    Invoke-Checked git @('init',$Name)
    Invoke-Checked git @('-C',$Name,'remote','add','origin',$Url)
    Invoke-Checked git @('-C',$Name,'fetch','--depth','1','origin',$Sha)
    if ($ExcludeBin) {
        Invoke-Checked git @('-C',$Name,'sparse-checkout','init','--no-cone')
        Invoke-Checked git @('-C',$Name,'sparse-checkout','set','/*','!/bin/')
    }
    Invoke-Checked git @('-C',$Name,'checkout','--detach','FETCH_HEAD')
    $actual = & git -C $Name rev-parse HEAD
    if ($LASTEXITCODE -or $actual -ne $Sha) { throw 'Commit divergente' }
    Invoke-Checked git @('-C',$Name,'fsck','--full')
}
try {
    $sourceSha = 'be97bc8f864fdd94b1c336c8ee62136578f0b080'
    $depsSha = '17c82cb8c06074497f371ec2045364783f2053ba'
    @{Source=$sourceSha;Deps=$depsSha;Recipe=$env:GITHUB_SHA;ImageOS=$env:ImageOS;ImageVersion=$env:ImageVersion;Run=$env:GITHUB_RUN_ID;Status='UNTESTED-NOT-APPROVED'} | ConvertTo-Json | Set-Content "$audit/provenance.json"
    Invoke-Checked cmake @('--version')
    Invoke-Checked ninja @('--version')
    Invoke-Checked git @('--version')
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
    $vs = & $vswhere -version '[17.0,18.0)' -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    if (-not $vs) { throw 'Visual Studio 2022 C++ ausente' }
    $vcvars = Join-Path $vs 'VC/Auxiliary/Build/vcvars64.bat'
    $envBatch = Join-Path $root 'load-vcvars.cmd'
    @("@echo off", "call `"$vcvars`" >nul", 'if errorlevel 1 exit /b 1', 'set') | Set-Content -LiteralPath $envBatch -Encoding ascii
    $lines = & cmd.exe /d /c $envBatch
    if ($LASTEXITCODE) { throw 'vcvars64 falhou' }
    foreach ($line in $lines) {
        if ($line -match '^([^=]+)=(.*)$') { [Environment]::SetEnvironmentVariable($Matches[1],$Matches[2],'Process') }
    }
    & cl /Bv 2>&1 | Out-Host # no input files; this information-only call can return nonzero
    Invoke-Checked perl @('-V')
    $nasmArchive = Join-Path $audit 'nasm-2.16.03-win64.zip'
    $nasmUrl = 'https://www.nasm.us/pub/nasm/releasebuilds/2.16.03/win64/nasm-2.16.03-win64.zip'
    Invoke-WebRequest $nasmUrl -OutFile $nasmArchive
    $nasmHash = (Get-FileHash $nasmArchive -Algorithm SHA256).Hash
    if ($nasmHash -ne '3EE4782247BCB874378D02F7EAB4E294A84D3D15F3F6EE2DE2F47A46AA7226E6') { throw 'NASM checksum mismatch' }
    Expand-Archive -LiteralPath $nasmArchive -DestinationPath (Join-Path $root 'tools')
    $env:PATH = (Join-Path $root 'tools/nasm-2.16.03') + ';' + $env:PATH
    @{Url=$nasmUrl;SHA256=$nasmHash;Trust='Official HTTPS download; pinned checksum corroborated by mod_http3 recipe; independent vendor signature not verified'} | ConvertTo-Json | Set-Content "$audit/nasm-provenance.json"
    Invoke-Checked nasm @('-v')
    $verification = Invoke-RestMethod "https://api.github.com/repos/xmrig/xmrig/commits/$sourceSha"
    $verification | ConvertTo-Json -Depth 30 | Set-Content "$audit/github-source-verification.json"
    if ($verification.sha -ne $sourceSha -or -not $verification.commit.verification.verified) { throw 'GitHub não confirmou assinatura do commit fonte' }
    Fetch-Exact 'source' 'https://github.com/xmrig/xmrig.git' $sourceSha -ExcludeBin
    $cmakePath = Join-Path $root 'source/CMakeLists.txt'
    $cmakeText = [IO.File]::ReadAllText($cmakePath)
    $packagingCondition = '    if (NOT ARM_TARGET)'
    if (($cmakeText.Split($packagingCondition).Count - 1) -ne 1) { throw 'Condição de empacotamento upstream mudou' }
    [IO.File]::WriteAllText($cmakePath,$cmakeText.Replace($packagingCondition,'    if (NOT ARM_TARGET AND WITH_MSR)'),[Text.UTF8Encoding]::new($false))
    & git -C source diff -- CMakeLists.txt | Set-Content "$audit/SOURCE-PACKAGING.patch" -Encoding utf8NoBOM
    if ($LASTEXITCODE) { throw 'Não foi possível registrar patch de empacotamento' }
    Fetch-Exact 'deps' 'https://github.com/xmrig/xmrig-deps.git' $depsSha
    Copy-Item deps/cmake/versions.cmake "$audit/dependency-lock.cmake"
    # Direct entry builds sources with VS2022, avoiding update.cmake's VS18-only auto-discovery.
    # msvc2026/x64 is the upstream output directory name, not a compiler override.
    Invoke-Checked cmake @('-S','deps','-B','deps-build','-G','Ninja','-DCMAKE_BUILD_TYPE=Release','-DCMAKE_C_COMPILER=cl','-DXMRIG_DEPS_TARGET=msvc2026/x64')
    Invoke-Checked cmake @('--build','deps-build','--parallel','2')
    $depsPath = (Join-Path $root 'deps/msvc2026/x64').Replace('\','/')
    Invoke-Checked cmake @('-S','source','-B','build','-G','Ninja','-DCMAKE_BUILD_TYPE=Release','-DCMAKE_C_COMPILER=cl','-DCMAKE_CXX_COMPILER=cl',"-DXMRIG_DEPS=$depsPath",'-DWITH_RANDOMX=ON','-DWITH_MSR=OFF','-DWITH_OPENCL=OFF','-DWITH_CUDA=OFF','-DWITH_NVML=OFF','-DWITH_ADL=OFF','-DWITH_DMI=OFF','-DWITH_AVX2=OFF','-DWITH_VAES=OFF','-DWITH_BENCHMARK=ON','-DWITH_TLS=ON','-DCMAKE_EXPORT_COMPILE_COMMANDS=ON','-DCMAKE_EXE_LINKER_FLAGS=/MAP /INCREMENTAL:NO /Brepro')
    $cache = Get-Content build/CMakeCache.txt -Raw
    if ($cache -notmatch '(?m)^WITH_MSR:BOOL=OFF\r?$' -or $cache -notmatch '(?m)^WITH_RANDOMX:BOOL=ON\r?$') { throw 'Opções divergentes' }
    $commands = Get-Content build/compile_commands.json -Raw
    Copy-Item build/CMakeCache.txt,build/compile_commands.json "$audit/"
    if ($commands -match '(?i)XMRIG_FEATURE_MSR|XMRIG_FIX_RYZEN|[\\/]Msr[^\\/]*\.cpp|[\\/]RxMsr\.cpp|[\\/]RxFix[^\\/]*\.cpp|march=native') { throw 'MSR ou flags nativas no grafo' }
    $specialized = @()
    foreach ($entry in ($commands | ConvertFrom-Json)) {
        if ($entry.command -match '(?i)/arch:AVX') {
            $fileName = [IO.Path]::GetFileName($entry.file)
            $expectedFlag = switch ($fileName) { 'argon2-avx2.c' { '/arch:AVX2' } 'argon2-avx512f.c' { '/arch:AVX512F' } default { throw "AVX em unidade não permitida: $($entry.file)" } }
            if ($entry.command -notmatch ([regex]::Escape($expectedFlag) + '(?=\s|$|\")')) { throw 'Flag especializada divergente' }
            $specialized += $entry
        }
    }
    $specialized | ConvertTo-Json -Depth 5 | Set-Content "$audit/specialized-argon2-commands.json"
    Invoke-Checked cmake @('--build','build','--parallel','2','--verbose')
    $exe = Join-Path $root 'build/xmrig.exe'
    if (-not (Test-Path $exe)) { throw 'Executável ausente' }
    $ascii = [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($exe))
    $unicode = [Text.Encoding]::Unicode.GetString([IO.File]::ReadAllBytes($exe))
    if (($ascii + $unicode) -match '(?i)WinRing0|failed to install.*driver') { throw 'Indicador de driver no PE' }
    & dumpbin /headers /imports $exe | Set-Content "$audit/pe-inspection.txt"
    if ($LASTEXITCODE) { throw 'dumpbin falhou' }
    $pe = Get-Content "$audit/pe-inspection.txt" -Raw
    if ($pe -notmatch '8664 machine \(x64\)' -or $pe -match '(?i)CreateService[AW]|OpenSCManager[AW]|StartService[AW]') { throw 'PE não x64 ou importação de serviço' }
    Invoke-Checked mt @('-nologo',"-inputresource:$exe;#1","-out:$audit/manifest.xml")
    if ((Get-Content "$audit/manifest.xml" -Raw) -notmatch 'level=["'']asInvoker["'']') { throw 'Manifesto exige revisão' }
    $candidate = Join-Path $audit 'candidate'
    New-Item -ItemType Directory -Path $candidate | Out-Null
    Copy-Item $exe "$candidate/xmrig.exe"
    Copy-Item source/LICENSE "$candidate/LICENSE-XMRIG"
    Copy-Item source/README.md "$candidate/UPSTREAM-README.md"
    'CANDIDATO NÃO TESTADO. Não recomendado para uso. MSR OFF verificado no grafo; execução, i3-550 e antivírus pendentes.' | Set-Content "$candidate/STATUS.txt"
    Copy-Item build/CMakeCache.txt,build/compile_commands.json "$audit/"
    Copy-Item build/*.map "$audit/" -ErrorAction SilentlyContinue
    # Source archives and dependency notices preserve the exact build inputs for review.
    Invoke-Checked git @('-C','source','archive','--format=zip',"--output=$audit/xmrig-corresponding-source.zip",'HEAD','.',':(exclude)bin')
    Invoke-Checked git @('-C','deps','archive','--format=zip',"--output=$audit/deps-build-recipe.zip",'HEAD','CMakeLists.txt','cmake','README.md')
    Copy-Item deps-build/downloads "$audit/dependency-source-archives" -Recurse
    Get-ChildItem $candidate -Recurse -File | ForEach-Object {
        if ($_.Extension -eq '.sys' -or $_.Name -match '(?i)winring') { throw 'Driver no pacote' }
    }
    Get-ChildItem $audit -Recurse -File | Where-Object { $_.Name -notin @('build-transcript.txt','FILES-SHA256.csv') } | ForEach-Object {
        [pscustomobject]@{Path=[IO.Path]::GetRelativePath($audit,$_.FullName);SHA256=(Get-FileHash $_.FullName -Algorithm SHA256).Hash;Bytes=$_.Length}
    } | Export-Csv "$audit/FILES-SHA256.csv" -NoTypeInformation
    # Never execute the candidate here: no pool, benchmark, service or driver.
} finally {
    Stop-Transcript
}
