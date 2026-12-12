<#
  RayBan Claude – open the Windows firewall (needs administrator rights)

  Tailscale-only: opens port 18790 ONLY on the Tailscale adapter and ONLY for devices from your own
  tailnet (100.64.0.0/10). The old rule for the private network (home Wi-Fi) is removed – the token is sent
  as plain HTTP, so it must never be reachable over a normal (hotel/café/home) Wi-Fi.
  Idempotent: safe to run again; the Tailscale rule is re-created with the current settings each time.
  With -Remove all rules are removed again (uninstall).
#>
param(
    [switch]$Remove,
    [int]$Port = 18790
)
$ErrorActionPreference = 'Stop'
$Lan = 'RayBan Claude'                     # legacy LAN rule (Private profile) – only removed, never created
$Tailnet = 'RayBan Claude (Tailscale)'
$TailnetRange = '100.64.0.0/10'
$TailscaleAdapter = 'Tailscale'

function Test-Rule($name) { [bool](Get-NetFirewallRule -DisplayName $name -ErrorAction SilentlyContinue) }
function Remove-RuleIfPresent($name) { if (Test-Rule $name) { Remove-NetFirewallRule -DisplayName $name } }

try {
    if ($Remove) {
        foreach ($name in @($Lan, $Tailnet)) { Remove-RuleIfPresent $name }
        Write-Host "  ✓ RayBan Claude firewall rules removed" -ForegroundColor Green
        exit 0
    }
    # Migration: drop the generic Private-profile LAN rule from older versions
    if (Test-Rule $Lan) {
        Remove-NetFirewallRule -DisplayName $Lan
        Write-Host "  ✓ Old home Wi-Fi rule removed (Tailscale-only now)" -ForegroundColor Green
    }
    if (Get-NetAdapter -Name $TailscaleAdapter -ErrorAction SilentlyContinue) {
        # Re-create instead of "create if missing": keeps the rule correct if port/range changed (still idempotent)
        Remove-RuleIfPresent $Tailnet
        New-NetFirewallRule -DisplayName $Tailnet -Direction Inbound -Protocol TCP -LocalPort $Port `
            -InterfaceAlias $TailscaleAdapter -RemoteAddress $TailnetRange -Action Allow | Out-Null
        Write-Host "  ✓ Port $Port open only for your Tailscale devices ($TailnetRange)" -ForegroundColor Green
    } else {
        Write-Host "  ! Tailscale is not installed – no port opened. Install Tailscale, then run this again." -ForegroundColor Yellow
        Write-Host "    (The iPhone connects to the PC only via Tailscale.)" -ForegroundColor Yellow
    }
} catch {
    Write-Host "  ! Could not set up the firewall: $($_.Exception.Message)" -ForegroundColor Yellow
    Start-Sleep -Seconds 6
    exit 1
}
