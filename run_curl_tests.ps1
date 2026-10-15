$ErrorActionPreference = 'Continue'
$root = $PSScriptRoot
$log = Join-Path $root 'curl_test_results.log'
Remove-Item $log -ErrorAction SilentlyContinue

function Log($text) {
    Add-Content -Path $log -Value $text
    Write-Host $text
}

# Kill anything already bound to port 8080 (e.g. a leftover hung dart process)
try {
    $existing = Get-NetTCPConnection -LocalPort 8080 -ErrorAction SilentlyContinue
    if ($existing) {
        $procId = $existing[0].OwningProcess
        Log "Found an existing process on port 8080 (PID $procId) - stopping it first."
        Stop-Process -Id $procId -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 1
    }
} catch {}

Log "===== Starting server (auth_server) ====="
$serverDir = Join-Path $root 'auth_server'
$job = Start-Job -ScriptBlock {
    Set-Location $using:serverDir
    dart run bin\server.dart
}
Start-Sleep -Seconds 4

$base = "http://localhost:8080"
$stamp = Get-Random
$testEmail = "qa.test.$stamp@example.com"
$testPass = "Test1234!"

Log ""
Log "===== T1-T3: Register + Login with valid credentials (AC1 endpoint exists, AC2 credentials validated, AC3 JWT returned) ====="
$registerBody = @{ name = "QA Test"; email = $testEmail; password = $testPass } | ConvertTo-Json
try {
    $reg = Invoke-WebRequest -Uri "$base/register" -Method Post -Body $registerBody -ContentType "application/json"
    Log "Register -> status $($reg.StatusCode), body: $($reg.Content)"
} catch {
    Log "Register FAILED: $($_.Exception.Message)"
}

$token = $null
$loginBody = @{ email = $testEmail; password = $testPass } | ConvertTo-Json
try {
    $loginResp = Invoke-WebRequest -Uri "$base/login" -Method Post -Body $loginBody -ContentType "application/json"
    Log "Login (valid creds) -> status $($loginResp.StatusCode), body: $($loginResp.Content)"
    $token = ($loginResp.Content | ConvertFrom-Json).token
    if ($token) {
        Log "PASS: token returned (length $($token.Length))"
    } else {
        Log "FAIL: no token field in response"
    }
} catch {
    Log "Login (valid creds) FAILED: $($_.Exception.Message)"
}

Log ""
Log "===== T5/S1: GET /me with a valid token, then with no token (AC5 protected endpoint, SR3 401) ====="
try {
    $meResp = Invoke-WebRequest -Uri "$base/me" -Headers @{ Authorization = "Bearer $token" }
    Log "/me WITH valid token -> status $($meResp.StatusCode), body: $($meResp.Content)"
} catch {
    $code = $_.Exception.Response.StatusCode.value__
    Log "/me WITH valid token -> FAILED, status $code (expected 200)"
}

try {
    $meNoTok = Invoke-WebRequest -Uri "$base/me"
    Log "/me WITHOUT token -> status $($meNoTok.StatusCode) -- FAIL, expected 401 but request succeeded"
} catch {
    $code = $_.Exception.Response.StatusCode.value__
    if ($code -eq 401) {
        Log "/me WITHOUT token -> status 401 -- PASS"
    } else {
        Log "/me WITHOUT token -> status $code -- unexpected (expected 401)"
    }
}

Log ""
Log "===== T6/N1: Login with the correct email but a wrong password (AC6 invalid login rejected) ====="
$badLoginBody = @{ email = $testEmail; password = "WrongPassword!" } | ConvertTo-Json
try {
    $badLogin = Invoke-WebRequest -Uri "$base/login" -Method Post -Body $badLoginBody -ContentType "application/json"
    Log "Wrong password -> status $($badLogin.StatusCode) -- FAIL, expected 401 but request succeeded"
} catch {
    $code = $_.Exception.Response.StatusCode.value__
    if ($code -eq 401) {
        Log "Wrong password -> status 401 -- PASS"
    } else {
        Log "Wrong password -> status $code -- unexpected (expected 401)"
    }
}

Log ""
Log "===== N2: Tampered token against /me (AC7 / token integrity) ====="
if ($token -and $token.Length -gt 10) {
    $tamperedToken = $token.Substring(0, $token.Length - 5) + "AAAAA"
    try {
        $tamperResp = Invoke-WebRequest -Uri "$base/me" -Headers @{ Authorization = "Bearer $tamperedToken" }
        Log "Tampered token -> status $($tamperResp.StatusCode) -- FAIL, expected 401 but request succeeded"
    } catch {
        $code = $_.Exception.Response.StatusCode.value__
        if ($code -eq 401) {
            Log "Tampered token -> status 401 -- PASS"
        } else {
            Log "Tampered token -> status $code -- unexpected (expected 401)"
        }
    }
} else {
    Log "Skipped - no valid token captured earlier"
}

Log ""
Log "===== S2: GET /admin as a non-admin user (SR4 403 Forbidden) ====="
try {
    $adminResp = Invoke-WebRequest -Uri "$base/admin" -Headers @{ Authorization = "Bearer $token" }
    Log "/admin as non-admin -> status $($adminResp.StatusCode) -- FAIL, expected 403 but request succeeded"
} catch {
    $code = $_.Exception.Response.StatusCode.value__
    if ($code -eq 403) {
        Log "/admin as non-admin -> status 403 -- PASS"
    } else {
        Log "/admin as non-admin -> status $code -- unexpected (expected 403)"
    }
}

Log ""
Log "===== Done. Stopping server. ====="
Stop-Job $job -ErrorAction SilentlyContinue
Remove-Job $job -Force -ErrorAction SilentlyContinue
try {
    $existing2 = Get-NetTCPConnection -LocalPort 8080 -ErrorAction SilentlyContinue
    if ($existing2) { Stop-Process -Id $existing2[0].OwningProcess -Force -ErrorAction SilentlyContinue }
} catch {}

Log "Results written to $log"
