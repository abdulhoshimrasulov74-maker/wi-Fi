@echo off
set "SELF=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$m='#P'+'S#'; $s=Get-Content -LiteralPath $env:SELF -Raw; Invoke-Expression $s.Substring($s.IndexOf($m))"
pause
exit /b
#PS#
$url = 'http://localhost:8765/'

$page = @'
<!doctype html><html lang="uz"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Wi-Fi tekshiruvchi</title>
<style>
body{margin:0;background:#101418;color:#eee;font-family:Segoe UI,Arial;text-align:center;padding:32px 16px}
button{font-size:20px;padding:14px 36px;border:0;border-radius:10px;background:#16a34a;color:#fff;cursor:pointer}
button:disabled{opacity:.5}
#term{display:none;max-width:820px;margin:24px auto;background:#000;color:#3f6;border:1px solid #333;border-radius:10px;padding:18px;text-align:left;font:15px Consolas,monospace;white-space:pre;overflow:auto;min-height:260px}
</style></head><body>
<h1>Wi-Fi tekshiruvchi</h1>
<button id="btn">Tekshirish</button>
<button id="pbtn">Parolni ko'rsatish</button>
<div id="term"></div>
<script>
const btn=document.getElementById('btn'),term=document.getElementById('term');
const line=t=>term.textContent+=t+'\n';
btn.onclick=async()=>{
  btn.disabled=true;term.style.display='block';term.textContent='';
  line('> Tizim ishga tushdi...');line('> Tarmoq tekshirilmoqda, kuting...');
  try{
    const r=await fetch('/scan');const d=await r.json();
    if(d.error){line('! '+d.error);}
    else{
      line('');line('IP'.padEnd(17)+'MAC'.padEnd(20)+'NOMI');line('-'.repeat(60));
      for(const x of d.list) line(x.ip.padEnd(17)+x.mac.padEnd(20)+x.name);
      line('');line('Topilgan qurilmalar: '+d.list.length);
    }
  }catch(e){line('! Xato. Qora konsol oynasi ochiq turganini tekshiring.');}
  btn.disabled=false;
};
const pbtn=document.getElementById('pbtn');
pbtn.onclick=async()=>{
  pbtn.disabled=true;term.style.display='block';term.textContent='';
  try{
    const d=await (await fetch('/pass')).json();
    if(d.error){line('! '+d.error);}
    else{line('Wi-Fi nomi: '+d.ssid);line('Parol:      '+d.password);}
  }catch(e){line('! Xato. Qora konsol oynasi ochiq turganini tekshiring.');}
  pbtn.disabled=false;
};
</script></body></html>
'@

function Get-WifiPass {
  $ssid = $null
  foreach ($l in (netsh wlan show interfaces)) { if ($l -match '^\s*SSID\s*:\s*(.+?)\s*$') { $ssid = $Matches[1]; break } }
  if (-not $ssid) { return @{ error = 'Wi-Fi ulanishi topilmadi (yoki Windows joylashuv ruxsati ochirilgan)' } }
  $dir = Join-Path $env:TEMP ([guid]::NewGuid().ToString())
  New-Item -ItemType Directory -Path $dir | Out-Null
  try {
    netsh wlan export profile name="$ssid" key=clear folder="$dir" | Out-Null
    $file = Get-ChildItem -LiteralPath $dir -Filter *.xml | Select-Object -First 1
    if (-not $file) { return @{ error = 'Saqlangan Wi-Fi profili topilmadi' } }
    [xml]$x = Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8
    $key = $x.WLANProfile.MSM.security.sharedKey
    if (-not $key) { return @{ error = 'Bu tarmoqda saqlangan parol yoq' } }
    if ($key.protected -eq 'true') { return @{ error = 'Faylni ong tugma bilan bosib, administrator sifatida ishga tushiring' } }
    return @{ ssid = $ssid; password = $key.keyMaterial }
  } finally { Remove-Item -LiteralPath $dir -Recurse -Force }
}

function Scan-Net {
  $c = Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway } | Select-Object -First 1
  if (-not $c) { return @{ error = 'Wi-Fi ulanishi topilmadi' } }
  $ip = $c.IPv4Address[0].IPAddress
  $gw = $c.IPv4DefaultGateway[0].NextHop
  $base = $ip -replace '\d+$', ''
  $tasks = 1..254 | ForEach-Object { (New-Object System.Net.NetworkInformation.Ping).SendPingAsync($base + $_, 800) }
  try { [Threading.Tasks.Task]::WaitAll($tasks) } catch {}
  $list = @(@{ ip = $ip; mac = ($c.NetAdapter.MacAddress + ''); name = 'Shu kompyuter' })
  $found = Get-NetNeighbor -AddressFamily IPv4 -InterfaceIndex $c.InterfaceIndex | Where-Object {
    $_.IPAddress.StartsWith($base) -and $_.IPAddress -ne ($base + '255') -and $_.IPAddress -ne $ip -and
    $_.State -ne 'Unreachable' -and $_.State -ne 'Incomplete' -and $_.LinkLayerAddress -ne '00-00-00-00-00-00'
  }
  foreach ($n in $found) {
    if ($n.IPAddress -eq $gw) { $name = 'Router' }
    else { try { $name = [Net.Dns]::GetHostEntry($n.IPAddress).HostName } catch { $name = 'Nomalum qurilma' } }
    $list += @{ ip = $n.IPAddress; mac = $n.LinkLayerAddress; name = $name }
  }
  return @{ list = @($list | Sort-Object { [version]$_.ip }) }
}

$server = New-Object System.Net.HttpListener
$server.Prefixes.Add($url)
try { $server.Start() } catch { Write-Host 'Dastur allaqachon ochiq yoki 8765 port band.'; return }
Write-Host "Dastur ishlayapti: $url"
Write-Host 'Toxtatish uchun shu oynani yoping.'
try { Start-Process 'chrome' $url } catch { Start-Process $url }

while ($server.IsListening) {
  $ctx = $server.GetContext()
  try {
    if ($ctx.Request.Url.AbsolutePath -eq '/scan') {
      try { $result = Scan-Net } catch { $result = @{ error = $_.Exception.Message } }
      $body = ConvertTo-Json -InputObject $result -Depth 4
      $ctx.Response.ContentType = 'application/json; charset=utf-8'
    } elseif ($ctx.Request.Url.AbsolutePath -eq '/pass') {
      try { $result = Get-WifiPass } catch { $result = @{ error = $_.Exception.Message } }
      $body = ConvertTo-Json -InputObject $result
      $ctx.Response.ContentType = 'application/json; charset=utf-8'
      $ctx.Response.Headers.Add('Cache-Control', 'no-store')
    } else {
      $body = $page
      $ctx.Response.ContentType = 'text/html; charset=utf-8'
    }
    $bytes = [Text.Encoding]::UTF8.GetBytes($body)
    $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
    $ctx.Response.Close()
  } catch {}
}
