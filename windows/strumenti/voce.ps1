# Fa dire una frase inventata alla voce inglese di Windows e la scrive in un file, 16 bit mono a 16 kHz. Uso: voce.ps1 <file.wav>   (Windows PowerShell: l'altra non ha System.Speech)
param([string]$file)
Add-Type -AssemblyName System.Speech
$v = New-Object System.Speech.Synthesis.SpeechSynthesizer
"Voci di Windows: $(($v.GetInstalledVoices() | ForEach-Object { $_.VoiceInfo.Name }) -join ', ')"
$v.SetOutputToWaveFile($file, (New-Object System.Speech.AudioFormat.SpeechAudioFormatInfo 16000, Sixteen, Mono))
$v.Speak('Today I did three sets of squats. Can you move the next workout to Friday?'); $v.Dispose()
