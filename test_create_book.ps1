Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

Add-Type @"
using System;
using System.Runtime.InteropServices;
public class Clicker3 {
    [DllImport("user32.dll")]
    public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")]
    public static extern void mouse_event(int dwFlags, int dx, int dy, int cButtons, int dwExtraInfo);
    public const int MOUSEEVENTF_LEFTDOWN = 0x02;
    public const int MOUSEEVENTF_LEFTUP = 0x04;
    public static void Click(int x, int y) {
        SetCursorPos(x, y);
        System.Threading.Thread.Sleep(100);
        mouse_event(MOUSEEVENTF_LEFTDOWN, 0, 0, 0, 0);
        System.Threading.Thread.Sleep(100);
        mouse_event(MOUSEEVENTF_LEFTUP, 0, 0, 0, 0);
        System.Threading.Thread.Sleep(100);
    }
    public static void TypeText(string text) {
        System.Windows.Forms.SendKeys.SendWait(text);
    }
}
"@

function Take-Screenshot($name) {
    Start-Sleep -Seconds 1
    $screen = [System.Windows.Forms.Screen]::PrimaryScreen
    $bmp = New-Object System.Drawing.Bitmap($screen.Bounds.Width, $screen.Bounds.Height)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($screen.Bounds.X, $screen.Bounds.Y, 0, 0, $bmp.Size)
    $bmp.Save("D:\ocr_app\$name.png", [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    Write-Output "$name saved"
}

$scale = 1.024

Write-Output "Navigating to Settings..."
[Clicker3]::Click([int](1025 * $scale), [int](1105 * $scale))
Start-Sleep -Seconds 2
Take-Screenshot "step1_settings"

Write-Output "Clicking '新建账本'..."
[Clicker3]::Click(250, 640)
Start-Sleep -Seconds 2
Take-Screenshot "step2_dialog"

Write-Output "Typing book name..."
[Clicker3]::TypeText("测试新账本")
Start-Sleep -Seconds 1
Take-Screenshot "step3_typed"

Write-Output "Clicking '确定'..."
[Clicker3]::Click(1350, 680)
Start-Sleep -Seconds 3
Take-Screenshot "step4_result"

Write-Output "Navigating to Home..."
[Clicker3]::Click([int](205 * $scale), [int](1105 * $scale))
Start-Sleep -Seconds 2
Take-Screenshot "step5_home"

Write-Output "Test complete!"
