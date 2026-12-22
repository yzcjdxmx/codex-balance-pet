param([string]$ProjectRoot = (Split-Path $PSScriptRoot -Parent))
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
. (Join-Path $ProjectRoot 'pet\sprite-frames.ps1')

function Assert-Sprite($Condition, [string]$Message) {
  if (-not $Condition) { throw $Message }
}

# Load the actual selection functions without running the desktop pet or account query.
$petSource = Join-Path $ProjectRoot 'pet\balance-pet.ps1'
$parseTokens = $null; $parseErrors = $null
$petAst = [Management.Automation.Language.Parser]::ParseFile($petSource, [ref]$parseTokens, [ref]$parseErrors)
Assert-Sprite ($parseErrors.Count -eq 0) 'The desktop pet has syntax errors.'
foreach ($name in @('Import-Bitmap', 'Set-Look', 'Set-PetCharacter', 'Get-RenderedExpression', 'Get-WorkingFrame', 'Get-SavedState', 'Save-PetPosition')) {
  $definition = $petAst.Find({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name }.GetNewClosure(), $true)
  Assert-Sprite ($null -ne $definition) ('Missing function: ' + $name)
  . ([scriptblock]::Create($definition.Extent.Text))
}
if (-not ('PetArt' -as [type])) {
  $artMatch = [regex]::Match([IO.File]::ReadAllText($petSource), '(?s)\$artCode = @''\r?\n(.*?)\r?\n''@')
  Assert-Sprite $artMatch.Success 'Missing artwork bounds helper.'
  Add-Type -TypeDefinition $artMatch.Groups[1].Value -ReferencedAssemblies @(
    [Drawing.Bitmap].Assembly.Location, [Drawing.Rectangle].Assembly.Location)
}

$assetDirectory = Join-Path $ProjectRoot 'pet\assets'
$fixture = Join-Path ([IO.Path]::GetTempPath()) ('pet-sprite-test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $fixture | Out-Null
$fixtureFiles = @()
$script:CharacterLooks = @{}
$script:Character = 'deepseek'
$script:Sprites = @{}
try {
  foreach ($file in @('pet-base.png', 'pet-normal.png', 'pet-blink.png', 'pet-look-03.png')) {
    $destination = Join-Path $fixture $file
    Copy-Item -LiteralPath (Join-Path $assetDirectory $file) -Destination $destination
    $fixtureFiles += $destination
  }
  $script:LookFiles = @(Get-PetLookFiles -AssetDirectory $fixture)
  Assert-Sprite ($script:LookFiles.Count -eq 2) 'Animation frames became selectable appearances.'
  Assert-Sprite (Set-Look -File $script:LookFiles[0]) 'Default appearance did not load.'
  Assert-Sprite ($script:Sprites.ContainsKey('normal') -and $script:Sprites.ContainsKey('blink')) 'Default eye frames are missing.'
  $normal = $script:Sprites['normal']; $blink = $script:Sprites['blink']
  Assert-Sprite ($normal.Width -eq 320 -and $normal.Height -eq 400 -and $blink.Size -eq $normal.Size) 'Eye frames have incompatible dimensions.'
  Assert-Sprite ($normal.GetPixel(0, 0).A -eq 0 -and $blink.GetPixel(0, 0).A -eq 0) 'Eye frames lost their transparent background.'
  $normalBounds = [PetArt]::AlphaBounds($normal, 8); $blinkBounds = [PetArt]::AlphaBounds($blink, 8)
  for ($i = 0; $i -lt 4; $i++) {
    Assert-Sprite ([Math]::Abs($normalBounds[$i] - $blinkBounds[$i]) -le 3) 'Eye frames move or resize the character silhouette.'
  }
  $eyesChanged = $false
  foreach ($x in @(103, 111, 119, 177, 186, 193)) {
    foreach ($y in @(171, 178, 185)) {
      if ($normal.GetPixel($x, $y).ToArgb() -ne $blink.GetPixel($x, $y).ToArgb()) { $eyesChanged = $true }
    }
  }
  Assert-Sprite $eyesChanged 'The eye frames are identical.'

  Assert-Sprite (Set-Look -File $script:LookFiles[1]) 'Alternate appearance did not load.'
  Assert-Sprite (-not $script:Sprites.ContainsKey('normal') -and -not $script:Sprites.ContainsKey('blink')) 'Default frames leaked into another appearance.'
  foreach ($expression in @('normal', 'blink')) {
    $destination = Join-Path $fixture ('pet-look-03-' + $expression + '.png')
    Copy-Item -LiteralPath (Join-Path $fixture ('pet-' + $expression + '.png')) -Destination $destination
    $fixtureFiles += $destination
  }
  $script:LookFiles = @(Get-PetLookFiles -AssetDirectory $fixture)
  Assert-Sprite ($script:LookFiles.Count -eq 2) 'Per-appearance frames became menu appearances.'
  Assert-Sprite (Set-Look -File $script:LookFiles[1]) 'Per-appearance frames did not reload.'
  Assert-Sprite ($script:Sprites.ContainsKey('normal') -and $script:Sprites.ContainsKey('blink')) 'Per-appearance frames were ignored.'
  Assert-Sprite (Set-Look -File $script:LookFiles[0]) 'Returning to the default appearance failed.'
  $now = Get-Date
  $script:Sprites['relaxed'] = [Drawing.Bitmap]::new(1, 1)
  $script:Sprites['hungry'] = [Drawing.Bitmap]::new(1, 1)
  $script:Sprites['request'] = [Drawing.Bitmap]::new(1, 1)
  $script:WorkingAtlas = [Drawing.Bitmap]::new(1, 1)
  $script:State = @{ TaskBusy = $false; Expression = 'normal'; LowBalance = $false; LastError = $null; AccountKind = 'quota'; LastInteraction = $now }
  Assert-Sprite ((Get-RenderedExpression -Now $now) -eq 'normal') 'A recent interaction should keep the selected appearance.'
  $script:State.LastInteraction = $now.AddSeconds(-45)
  Assert-Sprite ((Get-RenderedExpression -Now $now) -eq 'relaxed') 'Idle time should select the teacup sprite.'
  $script:State.Expression = 'greeting'
  Assert-Sprite ((Get-RenderedExpression -Now $now) -eq 'greeting') 'An interaction should override the idle appearance.'
  $script:State.Expression = 'sad'; $script:State.LowBalance = $true
  Assert-Sprite ((Get-RenderedExpression -Now $now) -eq 'request') 'Exhausted quota should select the empty-bowl sprite.'
  $script:State.AccountKind = 'balance'
  Assert-Sprite ((Get-RenderedExpression -Now $now) -eq 'hungry') 'Low API balance should select the hungry sprite.'
  $script:State.LastError = 'fixture error'
  Assert-Sprite ((Get-RenderedExpression -Now $now) -eq 'sad') 'A query error must not be presented as low balance.'
  $script:State.Expression = 'sleepy'; $script:State.TaskBusy = $true
  Assert-Sprite ((Get-RenderedExpression -Now $now) -eq 'working') 'An active task must take priority over sleep and balance poses.'
  $script:AssetDir = $assetDirectory
  $script:SpriteW = 320
  $script:SpriteH = 400
  $script:BaseX = 40
  $script:BaseY = 70
  $script:StateFile = Join-Path $fixture 'pet-state.json'
  $fixtureFiles += $script:StateFile
  $script:State.TaskPhase = 'thinking'
  $script:State.LastError = $null
  $script:State.LowBalance = $false
  $script:State.Expression = 'normal'
  $script:State.LastInteraction = $now
  Assert-Sprite (Set-PetCharacter gpt) 'Could not load GPT artwork.'
  Assert-Sprite (-not $script:WorkingAtlas -and -not $script:Sprites.blink) 'Whale frames leaked into GPT.'
  Assert-Sprite ($script:LookFiles.Count -eq 10 -and ($script:LookFiles | Sort-Object -Unique).Count -eq 10) 'Expected ten distinct GPT appearances.'
  foreach ($look in $script:LookFiles) {
    Assert-Sprite (Set-Look $look) "Could not select $look"
  }
  $coffee = Join-Path $assetDirectory 'gpt\pet-relaxed.png'
  Assert-Sprite (Set-Look $coffee) 'The coffee pose must be selectable.'
  $script:State.LookPreviewUntil = $now.AddSeconds(3)
  Assert-Sprite ((Get-RenderedExpression -Now $now) -eq 'normal') 'A task hid the selected pose preview.'
  Assert-Sprite ((Get-RenderedExpression -Now $now.AddSeconds(3)) -eq 'thinking') 'Task pose did not resume.'
  $script:State.LookPreviewUntil = [datetime]::MinValue
  foreach ($pose in 'base','dragging','thinking','working','sleepy','relaxed','sad','reset') {
    $sprite = $script:Sprites[$pose]
    $bounds = [PetArt]::AlphaBounds($sprite, 8)
    Assert-Sprite ($sprite.Width -eq 320 -and $sprite.Height -eq 400 -and $bounds[2] -gt 200 -and
      $bounds[3] -gt 250 -and $bounds[1] -gt 80 -and $sprite.GetPixel(0,0).A -eq 0) "Empty or cropped GPT sprite: $pose"
  }
  Assert-Sprite ((Get-RenderedExpression) -eq 'thinking' -and (Get-WorkingFrame) -eq 0) 'GPT should paint while thinking.'
  $script:State.TaskPhase = 'working'
  Assert-Sprite ((Get-RenderedExpression) -eq 'working') 'GPT should run during tool use.'
  $script:Drag = @{Active=$true;Moved=$true}
  Assert-Sprite ((Get-RenderedExpression) -eq 'dragging') 'Dragging should use the dizzy pose.'
  $script:Drag.Active = $false
  $script:State.TaskBusy = $false
  Assert-Sprite ((Get-RenderedExpression -Now $now) -eq 'normal' -and $script:LookFiles[$script:LookIndex] -eq $coffee) 'Manual pose lost after drag and task.'
  Assert-Sprite ((Get-RenderedExpression -Now $now.AddSeconds(45)) -eq 'relaxed') 'Automatic idle pose was lost.'
  Save-PetPosition
  $saved = Get-SavedState
  Assert-Sprite ($saved.Character -eq 'gpt' -and $saved.CharacterLooks.gpt -eq $coffee) 'GPT appearance was not persisted.'
  Assert-Sprite (Set-PetCharacter deepseek) 'Could not restore the whale character.'
  Assert-Sprite ($script:WorkingAtlas -and $script:Sprites.blink -and -not $script:Sprites.dragging) 'Whale frames were not restored.'
  Assert-Sprite (Set-PetCharacter gpt) 'Could not switch back to GPT.'
  Assert-Sprite ($script:LookFiles[$script:LookIndex] -eq $coffee) 'Character selection reset the last appearance.'
  'PASS: GPT artwork, task phases, drag, character switching and saved looks.'
  'PASS: real transparent eye frames, silhouette alignment, appearance-specific loading and no animation frames in the look menu.'
  'PASS: interaction, idle and account-state artwork mapping; query failures and active tasks retain priority.'
} finally {
  foreach ($sprite in $script:Sprites.Values) { $sprite.Dispose() }
  if ($script:WorkingAtlas) { $script:WorkingAtlas.Dispose() }
  foreach ($file in $fixtureFiles) { if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file } }
  Remove-Item -LiteralPath $fixture
}
