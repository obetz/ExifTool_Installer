; Inno Setup installer for ExifTool (Windows package built by build_release.ps1)
; 2019-06-21 Oliver Betz oliverbetz.de, reworked 2026
;
; Required defines (passed by build_release.ps1):
;   /DVersion=13.71   upstream ExifTool version
;   /DArch=64         32 or 64 (selects the Perl/launcher package and the install mode)
;   /O<dir>           output directory (overrides OutputDir below)

#ifndef Version
  #error "Define Version, e.g. /DVersion=13.71"
#endif
#ifndef Arch
  #error "Define Arch, 32 or 64: /DArch=64"
#endif

[Setup]
AppName=ExifTool
AppId=ExifTool
AppVersion={#Version}
; AppVerName is calculated from AppName and AppVersion
UninstallDisplayName=ExifTool {#Version} ({#Arch}-bit)
AppPublisher=Oliver Betz
AppPublisherURL=https://oliverbetz.de/pages/Artikel/ExifTool-for-Windows
AppSupportURL=https://oliverbetz.de/pages/Artikel/ExifTool-for-Windows
VersionInfoVersion={#Version}.0
VersionInfoDescription=ExifTool {#Version} ({#Arch}-bit) installer

; "classic" doesn't look bad, but...
WizardStyle=modern

; 64-bit install mode: Setup runs natively, {autopf} is Program Files, registry is the native view.
; The 32-bit package keeps the 32-bit Setup and therefore installs on any Windows.
#if Arch == "64"
  SetupArchitecture=x64
  ArchitecturesAllowed=x64compatible
  ArchitecturesInstallIn64BitMode=x64compatible
#endif

DefaultDirName={autopf}\ExifTool
AppendDefaultDirName=no
UninstallFilesDir={app}\exiftool_files

; solid reduces size from 9221 to 7443 (20% less)
SolidCompression=true

; the build script overrides this with /O
OutputDir=dist

; output name: ExifTool_install_13.71_64.exe
OutputBaseFilename=ExifTool_install_{#Version}_{#Arch}

; the build script puts the unpacked package into work\exiftool-<Version>_<Arch>
SourceDir=.\work\exiftool-{#Version}_{#Arch}

Uninstallable=WizardIsTaskSelected('uninstaller')

; the "recommended" entry depends on the following setting:
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog

; check whether we get a reg key if we suppress the uninstaller
CreateUninstallRegKey=WizardIsTaskSelected('uninstaller/uninstreg')

; the following doesn't hurt even if we don't change path, it just signals app to re-read the registry
ChangesEnvironment=true

; during development, we might want a log. Strange: There is no "uninstall logging"
; SetupLogging=true

[InstallDelete]
; remove modules that upstream dropped in newer versions; user files elsewhere are not touched
Type: filesandordirs; Name: "{app}\exiftool_files\lib\Image"

[Files]
Source: "ExifTool.exe"; DestDir: "{app}"; Components: program

Source: "exiftool_files\*"; Excludes: "\t, \html"; DestDir: "{app}\exiftool_files"; Flags: recursesubdirs; Components: program
Source: "exiftool_files\html\*"; DestDir: "{app}\exiftool_files\html"; Flags: recursesubdirs; Components: help
Source: "exiftool_files\t\*"; DestDir: "{app}\exiftool_files\t"; Flags: recursesubdirs; Components: selftest

[Tasks]
Name: "addtopath"; Description: "Add ExifTool to path"
Name: "uninstaller"; Description: "Make an uninstaller"; Flags: checkablealone
Name: "uninstaller/uninstreg"; Description: "Make an entry in Add/Remove Programs List"

[Components]
Name: "program"; Description: "ExifTool basic components"; Types: full compact custom; Flags: fixed
Name: "help"; Description: "HTML Documentation / Help Files"; Types: full
Name: "selftest"; Description: "Selftest Files (very special, hardly needed)"

[UninstallDelete]
; I can't get rid of the program directory even with the following entry
Type: dirifempty; Name: "{app}"
; OPEN ITEM: nothing is known to create this file any more; kept until confirmed obsolete
Type: files; Name: "{code:MyTempDir}\exiftool_{#Version}_{#Arch}_doc.txt"

[Types]
Name: "compact"; Description: "Compact installation"
Name: "full"; Description: "Full installation"
Name: "custom"; Description: "Custom installation"; Flags: iscustom

[Messages]
PrivilegesRequiredOverrideAllUsersRecommended   =Install for &all users
;PrivilegesRequiredOverrideAllUsers              =Install for &all users
PrivilegesRequiredOverrideCurrentUserRecommended=Install for &me only
;PrivilegesRequiredOverrideCurrentUser           =Install for &me only

[Code]

// Don't know how I can use Gettempdir directly, so I use a wrapper:
function MyTempDir(Param: String): String;
begin
  Result := Gettempdir
end;

// add or remove a Path entry
// Works on user or system Path depending on "admin" parameter
procedure AddRemovePath(Path: string; remove: Boolean; admin: Boolean);
var
  Paths: string;
  P: Integer;
  regroot: Integer;
  regkey: String;
  Len: Integer; // length of the entry plus its ';' separator, as stored
begin
  if admin then begin
    regroot := HKEY_LOCAL_MACHINE;
    regkey := 'SYSTEM\CurrentControlSet\Control\Session Manager\Environment';
  end else begin
    regroot := HKEY_CURRENT_USER;
    regkey := 'Environment';
  end;

  Paths := ''; // if RegQueryStringValue fails, it doesn't clear the string
  if not RegQueryStringValue(regroot, regkey, 'Path', Paths) then begin
    // Value missing is fine (it gets created below); a read failure on an existing value is not:
    // writing then would store only our entry and wipe the existing Path
    if RegValueExists(regroot, regkey, 'Path') then begin
      Log('ERROR: could not read PATH, leaving it unchanged');
      Exit;
    end;
    Log('PATH value does not exist yet, creating it');
  end;

  // "C:\X\" and "C:\X" are the same entry; normalize our value (root paths keep their '\')
  Path := RemoveBackslashUnlessRoot(Path);

  Log(Format('Try to add/strip entry [%s] as admin [%d]', [Path, admin]));
  Log(Format('PATH before is [%s]', [Paths]));
  // match the entry as stored, or stored with a trailing backslash
  Len := Length(Path) + 1;
  P := Pos(';' + Uppercase(Path) + ';', ';' + Uppercase(Paths) + ';');
  if P = 0 then begin
    P := Pos(';' + Uppercase(Path) + '\;', ';' + Uppercase(Paths) + ';');
    Len := Length(Path) + 2;
  end;
  if P > 1 then P := P - 1; // if our string is not the first entry

  // The Path value is REG_EXPAND_SZ on Windows; write it back as such so %VARIABLES% keep working
  if (P = 0) and (not remove) then begin
    if Length(Paths) > 0 then Path := ';' + Path; // avoid leading ';' if path was empty
    Paths := Paths + Path;
    Log(Format('Path [%s] added to PATH => [%s]', [Path, Paths]));
    if not RegWriteExpandStringValue(regroot, regkey, 'Path', Paths) then
      Log(Format('ERROR: could not write PATH to registry key [%s]', [regkey]));
  end;
  if (P > 0) and (remove) then begin
    Delete(Paths, P, Len);
    Log(Format('Path [%s] removed from PATH => [%s]', [Path, Paths]));
    if not RegWriteExpandStringValue(regroot, regkey, 'Path', Paths) then
      Log(Format('ERROR: could not write PATH to registry key [%s]', [regkey]));
  end;
end;

// add the PATH entry at the end of the install, when all files are in place
// (also works on re-runs, where ExifTool.exe itself is no longer copied)
procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then begin
    if WizardIsTaskSelected('addtopath') then
      AddRemovePath(ExpandConstant('{app}'), false, IsAdminInstallMode);
  end;
end;

// remove the PATH entry on uninstall, user and system Path
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then
  begin
    AddRemovePath(ExpandConstant('{app}'), true, false);
    AddRemovePath(ExpandConstant('{app}'), true, true); // will fail if we don't run with elevated rights
  end
end;
