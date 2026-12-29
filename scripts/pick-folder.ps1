# Mordor - Native Windows Folder Picker (STA)
# Uses IFileOpenDialog (FOS_PICKFOLDERS) owned by the current foreground window
# so the dialog opens cleanly on top of Mordor, with a Shell.Application fallback.

param(
    [string]$InitialPath = '',
    [string]$Title = 'Choose Mordor workspace folder'
)

$ErrorActionPreference = 'Stop'

function Write-PickedPath([string]$PathValue) {
    if ([string]::IsNullOrWhiteSpace($PathValue)) { return }
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    [Console]::OutputEncoding = $utf8
    [Console]::Out.Write($PathValue.Trim())
}

# Strategy 1: Modern Vista+ IFileOpenDialog
try {
    Add-Type -Language CSharp -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

public static class MordorFolderDialog {
    [DllImport("user32.dll")]
    private static extern IntPtr GetForegroundWindow();

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
    private static extern void SHCreateItemFromParsingName(
        string pszPath, IntPtr pbc, [MarshalAs(UnmanagedType.LPStruct)] Guid riid, out IShellItem ppv);

    [ComImport, Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")]
    private class FileOpenDialogClass { }

    [ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("42f85136-db7e-439c-85f1-e4075d135fc8")]
    private interface IFileOpenDialog {
        [PreserveSig] int Show(IntPtr parent);
        void SetFileTypes();
        void SetFileTypeIndex();
        void GetFileTypeIndex();
        void Advise();
        void Unadvise();
        void SetOptions(uint fos);
        void GetOptions(out uint fos);
        void SetDefaultFolder(IShellItem psi);
        void SetFolder(IShellItem psi);
        void GetFolder(out IShellItem ppsi);
        void GetCurrentSelection(out IShellItem ppsi);
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string pszName);
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string pszTitle);
        void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string pszText);
        void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string pszLabel);
        void GetResult(out IShellItem ppsi);
        void AddPlace(IShellItem psi, int alignment);
        void SetDefaultExtension([MarshalAs(UnmanagedType.LPWStr)] string pszDefaultExtension);
        void Close(int hr);
        void SetClientGuid();
        void ClearClientData();
        void SetFilter();
        void GetResults();
        void GetSelectedItems();
    }

    [ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("43826d1e-e718-42ee-bc55-a1e261c37bfe")]
    private interface IShellItem {
        void BindToHandler();
        void GetParent();
        void GetDisplayName(uint sigdnName, [MarshalAs(UnmanagedType.LPWStr)] out string ppszName);
        void GetAttributes();
        void Compare();
    }

    private const uint FOS_PICKFOLDERS     = 0x00000020;
    private const uint FOS_FORCEFILESYSTEM = 0x00000040;
    private const uint FOS_PATHMUSTEXIST   = 0x00000800;
    private const uint SIGDN_FILESYSPATH   = 0x80058000;
    private const int  ERROR_CANCELLED     = unchecked((int)0x800704C7);

    public static string Pick(string initialPath, string title) {
        var dlg = (IFileOpenDialog)new FileOpenDialogClass();
        try {
            uint opts;
            dlg.GetOptions(out opts);
            dlg.SetOptions(opts | FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST);
            if (!string.IsNullOrWhiteSpace(title)) {
                dlg.SetTitle(title);
            }
            if (!string.IsNullOrWhiteSpace(initialPath) && System.IO.Directory.Exists(initialPath)) {
                try {
                    IShellItem startItem;
                    SHCreateItemFromParsingName(initialPath, IntPtr.Zero, typeof(IShellItem).GUID, out startItem);
                    if (startItem != null) {
                        dlg.SetFolder(startItem);
                        Marshal.ReleaseComObject(startItem);
                    }
                } catch { }
            }
            IntPtr owner = GetForegroundWindow();
            int hr = dlg.Show(owner);
            if (hr != 0 && hr != ERROR_CANCELLED && owner != IntPtr.Zero) {
                hr = dlg.Show(IntPtr.Zero);
            }
            if (hr == ERROR_CANCELLED) return string.Empty;
            if (hr != 0) Marshal.ThrowExceptionForHR(hr);
            IShellItem item;
            dlg.GetResult(out item);
            if (item == null) return string.Empty;
            try {
                string path;
                item.GetDisplayName(SIGDN_FILESYSPATH, out path);
                return path ?? string.Empty;
            } finally {
                Marshal.ReleaseComObject(item);
            }
        } finally {
            Marshal.ReleaseComObject(dlg);
        }
    }
}
"@ -ErrorAction Stop

    $picked = [MordorFolderDialog]::Pick($InitialPath, $Title)
    Write-PickedPath $picked
    exit 0
} catch {
    # Fall through to Shell.Application (works even under ConstrainedLanguage)
}

# Strategy 2: Shell.Application BrowseForFolder (works under CLM without Add-Type)
try {
    $shell = New-Object -ComObject Shell.Application
    $folder = $shell.BrowseForFolder(0, $Title, 0x0051, 0)
    if ($folder -and $folder.Self -and $folder.Self.Path) {
        Write-PickedPath ([string]$folder.Self.Path)
    }
    exit 0
} catch { }

# Strategy 3: WinForms FolderBrowserDialog with topmost owner
try {
    Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
    $owner = New-Object System.Windows.Forms.Form
    $owner.TopMost = $true
    $owner.ShowInTaskbar = $false
    $owner.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
    $owner.Opacity = 0
    $owner.Size = New-Object System.Drawing.Size(1, 1)
    $owner.Show()
    $owner.Activate()
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = $Title
    $dlg.ShowNewFolderButton = $true
    if ($InitialPath -and (Test-Path -LiteralPath $InitialPath -PathType Container)) {
        $dlg.SelectedPath = $InitialPath
    }
    $res = $dlg.ShowDialog($owner)
    $owner.Close()
    $owner.Dispose()
    if ($res -eq [System.Windows.Forms.DialogResult]::OK -and $dlg.SelectedPath) {
        Write-PickedPath $dlg.SelectedPath
    }
    $dlg.Dispose()
    exit 0
} catch {
    exit 1
}
