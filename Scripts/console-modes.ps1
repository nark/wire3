# Runs a program in this console and says how the console was set before and after, for
# Scripts/screen-trial.py. The first argument holds variables, "NAME=value;NAME=value", or "none".
$variables = $args[0]; $program = $args[1]; $rest = @($args | Select-Object -Skip 2)
Add-Type -Namespace Trial -Name Console -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern System.IntPtr GetStdHandle(int which);
[DllImport("kernel32.dll")] public static extern bool GetConsoleMode(System.IntPtr handle, out uint mode);
[DllImport("kernel32.dll")] public static extern uint GetConsoleCP();
[DllImport("kernel32.dll")] public static extern uint GetConsoleOutputCP();
public static string State() {
  uint i, o; GetConsoleMode(GetStdHandle(-10), out i); GetConsoleMode(GetStdHandle(-11), out o);
  return i + " " + o + " " + GetConsoleCP() + " " + GetConsoleOutputCP();
}
'@
if ($variables -ne 'none') { foreach ($pair in $variables -split ';') { $name, $value = $pair -split '=', 2; Set-Item "Env:$name" $value } }
[Console]::Out.WriteLine("BEFORE " + [Trial.Console]::State() + " .")
$start = New-Object System.Diagnostics.ProcessStartInfo $program
$start.UseShellExecute = $false
$start.Arguments = ($rest | ForEach-Object { '"' + $_ + '"' }) -join ' '
$process = [System.Diagnostics.Process]::Start($start)
$process.WaitForExit()
[Console]::Out.WriteLine("AFTER " + [Trial.Console]::State() + " .")
[Console]::Out.WriteLine("STATUS " + $process.ExitCode + " .")
