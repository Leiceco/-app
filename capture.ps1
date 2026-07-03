Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

Add-Type @"
using System;
using System.Runtime.InteropServices;
public class Clicker2 {
    [DllImport("user32.dll")]
    public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")]
    public static extern void mouse_event(int dwFlags, int dx, int dy, int cButtons, int dwExtraInfo);
    public const int MOUSEEVENTF_LEFTDOWN = 0x02;
    public const int MOUSEEVENTF_LEFTUP = 0x04;
    public static void Click(int x, int y) {
        SetCursorPos(x, y);
        System.Threading.Thread.Sleep(80);
        mouse_event(MOUSEEVENTF_LEFTDOWN, 0, 0, 0, 0);
        System.Threading.Thread.Sleep(80);
        mouse_event(MOUSEEVENTF_LEFTUP, 0, 0, 0, 0);
        System.Threading.Thread.Sleep(80);
    }
}
"@

function Take-Screenshot($name) {
    $screen = [System.Windows.Forms.Screen]::PrimaryScreen
    $bmp = New-Object System.Drawing.Bitmap($screen.Bounds.Width, $screen.Bounds.Height)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($screen.Bounds.X, $screen.Bounds.Y, 0, 0, $bmp.Size)
    $bmp.Save("D:\ocr_app\$name.png", [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    Write-Output "$name saved"
}

$scale = 1.024

Write-Output "1. Home"
Start-Sleep -Seconds 1
Take-Screenshot "test_home"

Write-Output "2. Settings"
[Clicker2]::Click([int](1025 * $scale), [int](1105 * $scale))
Start-Sleep -Seconds 2
Take-Screenshot "test_settings"

Write-Output "3. Click '新建账本'"
[Clicker2]::Click(250, 640)
Start-Sleep -Seconds 2
Take-Screenshot "test_dialog"

Write-Output "4. Type book name and confirm"
[System.Windows.Forms.SendKeys]::SendWait('VerifyBook')
Start-Sleep -Seconds 1
Take-Screenshot "test_typed"

Write-Output "5. Click OK"
[Clicker2]::Click(1350, 680)
Start-Sleep -Seconds 3
Take-Screenshot "test_book_result"

Write-Output "6. Back to Home"
[Clicker2]::Click([int](205 * $scale), [int](1105 * $scale))
Start-Sleep -Seconds 2
Take-Screenshot "test_final_home"

Write-Output "Done!"
