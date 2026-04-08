# ============================================================
#  VisualSVN Management API - Pure PowerShell HTTP Listener
#  No Python, no Node, no extra installs required.
#
#  Listens on http://+:5000  (all interfaces, port 5000)
#  Access from office PC: http://svn.semikron.danfoss.net:5000
#
#  Run as Administrator:
#    powershell -ExecutionPolicy Bypass -File D:\svn-api\api.ps1
# ============================================================

# Add VisualSVN Server module path to the session search path
$vsModulePath = "D:\SVN\VisualSVN Server\PowerShellModules\VisualSVN"
if (Test-Path $vsModulePath) {
    $env:PSModulePath = $vsModulePath + ";" + $env:PSModulePath
} else {
    # Fallback: search the entire install dir for the module
    $found = Get-ChildItem "D:\SVN\VisualSVN Server" -Recurse -Filter "VisualSVN.psd1" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($found) {
        $env:PSModulePath = $found.DirectoryName + ";" + $env:PSModulePath
    } else {
        Write-Error "Cannot find VisualSVNServerModule under D:\SVN\VisualSVN Server. Check the install path."
        exit 1
    }
}
Import-Module VisualSVN -ErrorAction Stop

$Prefix        = "http://+:9876/"
$DashboardFile = "D:\svn-dashboard\index.html"
$LogFile       = "D:\svn-api\logs\api.log"
$AllowedPrefixes = @("10.", "192.168.", "172.", "127.", "::1")

# Ensure log directory exists
$logDir = Split-Path $LogFile
if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir | Out-Null }

function Write-Log($msg) {
    $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  $msg"
    Add-Content -Path $LogFile -Value $line
    Write-Host $line
}

# ---- IP allow check ----
function Test-AllowedIP($ip) {
    foreach ($prefix in $AllowedPrefixes) {
        if ($ip.StartsWith($prefix)) { return $true }
    }
    return $false
}

# ---- Sanitise input - strip PowerShell-dangerous chars ----
function Guard($value) {
    if (-not $value) { return "" }
    return ($value -replace '["`$;|&()<>]', '').Trim()
}

# ---- Build a JSON response string ----
function JsonOK($stdout) {
    $escaped = $stdout -replace '\\', '\\' -replace '"', '\"' -replace "`r`n", '\n' -replace "`n", '\n'
    return '{"success":true,"stdout":"' + $escaped + '","stderr":""}'
}
function JsonFail($stderr) {
    $escaped = $stderr -replace '\\', '\\' -replace '"', '\"' -replace "`r`n", '\n' -replace "`n", '\n'
    return '{"success":false,"stdout":"","stderr":"' + $escaped + '"}'
}

# ---- Execute a PowerShell scriptblock and capture output ----
function Invoke-SVN([scriptblock]$Block) {
    try {
        $out = & $Block 2>&1
        $stdout = ($out | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }) -join "`n"
        $errors = ($out | Where-Object { $_ -is  [System.Management.Automation.ErrorRecord] }) -join "`n"
        if ($errors) { return JsonFail $errors }
        return JsonOK $stdout
    } catch {
        return JsonFail $_.Exception.Message
    }
}

# ---- Parse JSON body from request ----
function Get-Body($request) {
    try {
        $reader = New-Object System.IO.StreamReader($request.InputStream, $request.ContentEncoding)
        $raw = $reader.ReadToEnd()
        return ConvertFrom-Json $raw
    } catch { return $null }
}

# ---- Send response ----
function Send-Response($context, $body, $statusCode = 200) {
    $context.Response.StatusCode      = $statusCode
    $context.Response.ContentType     = "application/json"
    $context.Response.Headers.Add("Access-Control-Allow-Origin",  "*")
    $context.Response.Headers.Add("Access-Control-Allow-Headers", "Content-Type")
    $context.Response.Headers.Add("Access-Control-Allow-Methods", "POST, GET, OPTIONS")
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($body)
    $context.Response.ContentLength64 = $bytes.Length
    $context.Response.OutputStream.Write($bytes, 0, $bytes.Length)
    $context.Response.OutputStream.Close()
}

# ============================================================
#  Route handlers
# ============================================================

function Handle-RepoCreate($body) {
    $name   = Guard $body.name
    $struct = $body.defaultStructure
    if (-not $name) { return JsonFail "Repository name is required." }
    Invoke-SVN {
        New-SvnRepository -Name $name
        if ($struct) {
            # Try native parameter first, fall back to manual svn mkdir
            try {
                $repoUrl = (Get-SvnRepository -Name $name).Url
                & "svn" mkdir "$repoUrl/trunk" "$repoUrl/branches" "$repoUrl/tags" -m "Created default structure" --non-interactive 2>&1 | Out-Null
                Write-Output "OK: Repository '$name' created with trunk/branches/tags."
            } catch {
                Write-Output "OK: Repository '$name' created (default folders skipped: $($_.Exception.Message))."
            }
        } else {
            Write-Output "OK: Repository '$name' created."
        }
    }
}

function Handle-RepoDelete($body) {
    $name = Guard $body.name
    if (-not $name) { return JsonFail "Repository name is required." }
    Invoke-SVN {
        Remove-SvnRepository -Name $name
        Write-Output "OK: Repository '$name' deleted."
    }
}

function Handle-RepoList {
    Invoke-SVN { Get-SvnRepository | Format-Table Name, Path -AutoSize | Out-String }
}

function Handle-UserCreate($body) {
    $name     = Guard $body.name
    $authType = $body.authType   # "Svn" or "Windows"
    $pwd      = $body.password

    if (-not $name) { return JsonFail "Username is required." }

    if ($authType -eq "Windows") {
        # Windows/AD users already exist in AD - verify the account is reachable
        Invoke-SVN {
            $adUser = ([ADSISearcher] "samAccountName=$name").FindOne()
            if (-not $adUser) { throw "Windows/AD account '$name' not found in Active Directory." }
            Write-Output "OK: Windows/AD account '$name' verified. Use this name when setting access rules."
        }
    } else {
        # SVN local user - create with password
        if (-not $pwd) { return JsonFail "Password is required for SVN local users." }
        Invoke-SVN {
            $secPwd = ConvertTo-SecureString $pwd -AsPlainText -Force
            New-SvnLocalUser -Name $name -Password $secPwd
            Write-Output "OK: SVN local user '$name' created."
        }
    }
}

function Handle-UserDelete($body) {
    $name     = Guard $body.name
    $authType = $body.authType   # "Svn" or "Windows"
    if (-not $name) { return JsonFail "Username is required." }

    if ($authType -eq "Windows") {
        # Windows/AD users are not stored in VisualSVN - remove their access rules instead
        Invoke-SVN {
            Get-SvnRepository | ForEach-Object {
                $rules = Get-SvnAccessRule -Repository $_ | Where-Object { $_.Principal -like "*$name*" }
                $rules | ForEach-Object { Remove-SvnAccessRule -Repository $_ -AccountName $name -ErrorAction SilentlyContinue }
            }
            Write-Output "OK: All access rules for Windows/AD account '$name' removed."
        }
    } else {
        Invoke-SVN {
            Remove-SvnLocalUser -Name $name
            Write-Output "OK: SVN local user '$name' deleted."
        }
    }
}

function Handle-UserList {
    Invoke-SVN {
        $svn = Get-SvnLocalUser | Select-Object @{N='Name';E={$_.Name}}, @{N='Type';E={'SVN Local'}}
        # Windows/AD principals are visible via access rules
        $winPrincipals = Get-SvnRepository | ForEach-Object {
            Get-SvnAccessRule -Repository $_
        } | Where-Object { $_.Principal -notmatch "^[^\\]+$" } |
            Select-Object -ExpandProperty Principal -Unique |
            ForEach-Object { [PSCustomObject]@{Name=$_; Type='Windows/AD'} }
        $all = @($svn) + @($winPrincipals)
        if ($all) { $all | Sort-Object Type, Name | Format-Table Name, Type -AutoSize | Out-String }
        else { "No users found." }
    }
}

function Handle-GroupCreate($body) {
    $name = Guard $body.name
    if (-not $name) { return JsonFail "Group name is required." }
    Invoke-SVN {
        New-SvnLocalGroup -Name $name
        Write-Output "OK: Group '$name' created."
    }
}

function Handle-GroupAddMember($body) {
    $group = Guard $body.group
    $user  = Guard $body.user
    if (-not $group -or -not $user) { return JsonFail "Group and user are required." }
    Invoke-SVN {
        $groupObj = Get-SvnLocalGroup -Name $group
        $userObj  = Get-SvnLocalUser  -Name $user
        Add-SvnLocalGroupMember -LocalGroup $groupObj -Member $userObj
        Write-Output "OK: '$user' added to '$group'."
    }
}

function Handle-GroupList {
    Invoke-SVN { Get-SvnLocalGroup | Format-Table Name -AutoSize | Out-String }
}

function Handle-PermSet($body) {
    $repo      = Guard $body.repo
    $principal = Guard $body.principal
    $access    = $body.access
    $path      = Guard $body.path
    if (-not $repo -or -not $principal) { return JsonFail "Repo and principal are required." }
    if ($access -notin @("ReadWrite","ReadOnly","NoAccess")) { return JsonFail "Invalid access level." }
    Invoke-SVN {
        $repoObj = Get-SvnRepository -Name $repo
        $svnPath = if ($path) { $path } else { "/" }
        Add-SvnAccessRule -RepositoryObject $repoObj -AccountName $principal -Access $access -Path $svnPath
        Write-Output "OK: '$principal' -> $access on '$repo'."
    }
}

function Handle-Onboard($body) {
    $repo   = Guard $body.repo
    $group  = Guard $body.group
    $users  = $body.users | ForEach-Object { Guard $_ } | Where-Object { $_ }
    $pwd    = $body.password
    $access = $body.access
    if (-not $repo -or -not $group -or -not $users -or -not $pwd) {
        return JsonFail "All fields are required."
    }
    if ($access -notin @("ReadWrite","ReadOnly")) { return JsonFail "Invalid access level." }
    Invoke-SVN {
        $secPwd = ConvertTo-SecureString $pwd -AsPlainText -Force
        New-SvnRepository -Name $repo
        $repoUrl = (Get-SvnRepository -Name $repo).Url
        & "svn" mkdir "$repoUrl/trunk" "$repoUrl/branches" "$repoUrl/tags" -m "Created default structure" --non-interactive 2>&1 | Out-Null
        Write-Output "Repo '$repo' created."
        New-SvnLocalGroup -Name $group
        Write-Output "Group '$group' created."
        $groupObj = Get-SvnLocalGroup -Name $group
        foreach ($u in $users) {
            New-SvnLocalUser -Name $u -Password $secPwd
            $userObj = Get-SvnLocalUser -Name $u
            Add-SvnLocalGroupMember -LocalGroup $groupObj -Member $userObj
            Write-Output "  + '$u' created and added to group."
        }
        $repoObj = Get-SvnRepository -Name $repo
        Add-SvnAccessRule -RepositoryObject $repoObj -AccountName $group -Access $access -Path "/"
        Write-Output "OK: Onboarding complete. '$group' has $access on '$repo'."
    }
}

# ============================================================
#  Main listener loop
# ============================================================

# Clean up any stale HTTP.sys reservation from a previous crash
Write-Log "Cleaning up any existing port 5000 reservation..."
netsh http delete urlacl url=$Prefix 2>&1 | Out-Null

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add($Prefix)

try {
    $listener.Start()
} catch {
    Write-Log "ERROR: Could not start listener - $($_.Exception.Message)"
    Write-Log "Try running: netsh http delete urlacl url=$Prefix"
    exit 1
}

Write-Log "VisualSVN API listening on $Prefix"

try {
    while ($listener.IsListening) {
        $context = $listener.GetContext()
        $req     = $context.Request
        $url     = $req.Url.AbsolutePath.TrimEnd('/')
        $method  = $req.HttpMethod
        $ip      = $req.RemoteEndPoint.Address.ToString()

        # CORS preflight
        if ($method -eq "OPTIONS") {
            Send-Response $context '{}'
            continue
        }

        # IP check
        if (-not (Test-AllowedIP $ip)) {
            Write-Log "BLOCKED $ip  $url"
            Send-Response $context (JsonFail "Access denied.") 403
            continue
        }

        Write-Log "$method  $url  from $ip"

        $body = if ($method -eq "POST") { Get-Body $req } else { $null }

        $result = switch ($url) {
            "/api/health"          { '{"status":"ok","service":"VisualSVN API"}' }
            "/api/repo/create"     { Handle-RepoCreate   $body }
            "/api/repo/delete"     { Handle-RepoDelete   $body }
            "/api/repo/list"       { Handle-RepoList }
            "/api/user/create"     { Handle-UserCreate   $body }
            "/api/user/delete"     { Handle-UserDelete   $body }
            "/api/user/list"       { Handle-UserList }
            "/api/group/create"    { Handle-GroupCreate  $body }
            "/api/group/add-member"{ Handle-GroupAddMember $body }
            "/api/group/list"      { Handle-GroupList }
            "/api/perm/set"        { Handle-PermSet      $body }
            "/api/onboard"         { Handle-Onboard      $body }
            { $_ -in "/", "/dashboard", "/dashboard/" } {
                # Serve the dashboard HTML directly
                if (Test-Path $DashboardFile) {
                    $html  = Get-Content $DashboardFile -Raw -Encoding UTF8
                    $bytes = [System.Text.Encoding]::UTF8.GetBytes($html)
                    $context.Response.StatusCode  = 200
                    $context.Response.ContentType = "text/html; charset=utf-8"
                    $context.Response.Headers.Add("Access-Control-Allow-Origin", "*")
                    $context.Response.ContentLength64 = $bytes.Length
                    $context.Response.OutputStream.Write($bytes, 0, $bytes.Length)
                    $context.Response.OutputStream.Close()
                    continue
                } else {
                    JsonFail "Dashboard file not found at $DashboardFile"
                }
            }
            default                { JsonFail "Unknown route: $url" }
        }

        Send-Response $context $result
    }
} finally {
    if ($listener.IsListening) { $listener.Stop() }
    $listener.Close()
    netsh http delete urlacl url=$Prefix 2>&1 | Out-Null
    Write-Log "Listener stopped and port released."
}
