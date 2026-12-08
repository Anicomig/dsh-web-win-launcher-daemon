// ============================================================================
//  code.iss —— 手写片段：[Code] 段（Pascal Script）
//
//  由 build\Build-Release.ps1 原样拼进生成的 DshLauncher.iss 的 [Code] 段。
//  改这个文件后要重新生成 .iss（-EmitIssOnly）并提交。
//
//  这里只做三件事，**不承担任何业务逻辑**：
//    ① 三态检测（FRESH / REPAIR）—— 读 %APPDATA%\DshLauncher\install.json
//    ② 决定要不要迁移（旧布局 -> Migrate.ps1）
//    ③ 装完把自己复制成 {app}\Install.exe
//
//  真正"探测 node.exe、写配置、生成 defaults.json、建快捷方式"全在
//  scripts\Install.ps1 / Migrate.ps1 里 —— 它们是唯一实现，这里一行都不重写。
//
//  为什么要用 GetEnvironmentVariable('APPDATA') 而不是 {userappdata}：
//  PowerShell 侧的 Get-DataDir 用的是 $env:APPDATA，两边必须一致；
//  而且测试要把数据目录重定向到临时目录，只有环境变量能被重定向。
// ============================================================================

var
  DshState: String;      { 'FRESH' | 'REPAIR' }
  DshRoot: String;       { 检测到的既有安装根（仅 REPAIR 时有值） }
  DshOldRoot: String;    { 旧布局的根（仅需要迁移时有值） }
  MigrateNeeded: Boolean;

{ 注意：Inno Pascal Script **不支持 `forward` 声明**。
  所以被 CurStepChanged 调用的 RunInitialization 必须定义在它**之前**，
  不能像普通 Pascal 那样先声明后定义。 }

{ ---------------------------------------------------------------------------
  从 install.json 里读出 installRoot。

  这不是通用 JSON 解析器，只认 Write-InstallJson 写出的固定形状：
      键 installRoot，值是双引号包起来的路径，反斜杠转义成两个。

  注意 Delete 的长度是 **13**（键名连两侧引号：1 + 11 + 1）。
  写成 11 会留下尾巴，后面找引号时命中的就是键名自己的收尾引号，
  结果变成垃圾 —— 从外部目录启动时检测不到既有安装。
  --------------------------------------------------------------------------- }
function ReadInstallRootFromJson(const JsonPath: String): String;
var
  Raw: AnsiString;
  T: String;
  P, Q, R: Integer;
begin
  Result := '';
  if not FileExists(JsonPath) then Exit;

  { Inno 6 是 Unicode 版：LoadStringFromFile 的第二个参数原型是 AnsiString
    而不是 String（官方 Unicode 文档里明确列了这条变更）。
    直接把 String 传进去会报 "Type mismatch"。 }
  if not LoadStringFromFile(JsonPath, Raw) then Exit;
  T := String(Raw);

  P := Pos('"installRoot"', T);
  if P = 0 then Exit;
  { 只删键名本身（13 个字符）。它前面的 { 与后面的 : 都还在。 }
  Delete(T, P, 13);

  P := Pos(':', T);
  if P = 0 then Exit;
  Delete(T, P, 1);

  Q := Pos('"', T);
  if Q = 0 then Exit;
  Delete(T, Q, 1);

  R := Pos('"', T);
  if R = 0 then Exit;

  Result := Copy(T, 1, R - 1);

  { 上面删完键名后，路径前面还残留着 JSON 的开头 { ——
    实测结果是 "{C:\test\app"。这里把开头非盘符的字符切掉：
    路径一定以 X: 或 \\ 开头，所以一直切到第一个字母+冒号为止。 }
  while (Length(Result) > 2) and (Result[2] <> ':') and (Copy(Result, 1, 2) <> '\\') do
    Delete(Result, 1, 1);

  { JSON 里的反斜杠是转义的（两个），还原成单个。
    StringChangeEx 是**原地修改**（var 参数），返回 Boolean 表示是否成功 ——
    不要写成 Result := StringChangeEx(...)，那是类型不匹配。 }
  StringChangeEx(Result, '\\', '\', True);
end;

{ 数据目录：%APPDATA%\DshLauncher（与 PowerShell 侧 Get-DataDir 的第 4 条规则一致）。

  注意函数名是 GetEnv，**不是** GetEnvironmentVariable —— 后者是 Windows API / .NET
  的名字，Inno Pascal Script 里不存在（会报 Unknown identifier）。 }
function DshDataDir: String;
begin
  Result := GetEnv('APPDATA');
  if Result = '' then Result := ExpandConstant('{userappdata}');
  Result := Result + '\DshLauncher';
end;

{ 旧布局识别：<Root>\DshLauncher\DshLauncher.exe 或 <Root>\DshLauncher\dist\DshLauncher.exe }
function IsOldLayout(const Root: String): Boolean;
begin
  Result := False;
  if Root = '' then Exit;
  if FileExists(Root + '\DshLauncher\DshLauncher.exe') then Result := True
  else if FileExists(Root + '\DshLauncher\dist\DshLauncher.exe') then Result := True;
end;

{ 三态检测。① install.json 优先；② 自身目录同时有 launcher\ 与 daemon\ 作为兜底；
  ③ 都不成立 = FRESH。② 绝不覆盖 ①。 }
function DetectState: String;
var
  Root, SelfDir, DataDir: String;
begin
  DshRoot := '';
  DshOldRoot := '';
  MigrateNeeded := False;

  { ① install.json }
  DataDir := DshDataDir;
  Root := ReadInstallRootFromJson(DataDir + '\install.json');
  if (Root <> '') and DirExists(Root) then
  begin
    DshRoot := Root;
    Result := 'REPAIR';
  end
  else
  begin
    { ② 自身目录的兜底 }
    SelfDir := ExtractFileDir(ExpandConstant('{srcexe}'));
    if DirExists(SelfDir + '\launcher') and DirExists(SelfDir + '\daemon') then
    begin
      DshRoot := SelfDir;
      Result := 'REPAIR';
    end
    else
    begin
      Result := 'FRESH';
    end;
  end;

  { 需要迁移吗？ }
  if (DshRoot <> '') and IsOldLayout(DshRoot) then
  begin
    MigrateNeeded := True;
    DshOldRoot := DshRoot;
  end;
end;

{ [Run] 的 Check 参数用 }
function ShouldMigrate: Boolean;
begin
  Result := MigrateNeeded;
end;

function DetectedOldRoot: String;
begin
  Result := DshOldRoot;
end;

{ ---------------------------------------------------------------------------
  InitializeSetup —— 三态分派。
  FRESH  -> 直接走向导。
  REPAIR -> 静默模式按"修复"处理（目录由 /DIR= 指定）；
            交互模式弹三选一：是=修到该目录 / 否=全新 / 取消=先卸载。
  --------------------------------------------------------------------------- }
function InitializeSetup: Boolean;
var
  Answer: Integer;
  UninstExe: String;
  ResultCode: Integer;
begin
  Result := True;
  DshState := DetectState;

  if DshState = 'REPAIR' then
    Log('DSHSTATE=REPAIR DSHROOT=' + DshRoot)
  else
    Log('DSHSTATE=FRESH');

  if MigrateNeeded then
    Log('DSMIGRATE=1 DSMIGRATEROOT=' + DshOldRoot);

  if DshState <> 'REPAIR' then Exit;

  { 静默安装：按"修复"处理，目录由 /DIR= 指定，不弹框 }
  if WizardSilent then Exit;

  Answer := MsgBox(FmtMessage(CustomMessage('RepairMsg'), [DshRoot]),
                   mbConfirmation, MB_YESNOCANCEL);

  if Answer = IDYES then
  begin
    { 预置安装目录：写 InstallLocation，Inno 会拿它当目录页默认值 }
    RegWriteStringValue(HKCU,
      'Software\Microsoft\Windows\CurrentVersion\Uninstall\{{{#AppId}}_is1',
      'InstallLocation', DshRoot);
    Log('DSHPRESETDIR=' + DshRoot);
    Result := True;
  end
  else if Answer = IDNO then
  begin
    Log('DSHCHOICE=FRESH');
    Result := True;
  end
  else
  begin
    { 取消 = 先卸载 }
    UninstExe := DshRoot + '\uninstall.exe';
    if FileExists(UninstExe) then
    begin
      Log('DSHCHOICE=UNINSTALL ' + UninstExe);
      Exec(UninstExe, '', DshRoot, SW_SHOWNORMAL, ewWaitUntilTerminated, ResultCode);
    end
    else
    begin
      MsgBox(FmtMessage(CustomMessage('UninstallMissing'), [UninstExe]), mbError, MB_OK);
    end;
    Result := False;
  end;
end;

{ ---------------------------------------------------------------------------
  RunInitialization —— 跑 Install.ps1（或 Migrate.ps1），检查退出码。

  这是 [Code] 里唯一一处"执行业务脚本"的地方，且它不解析任何输出、
  不做任何判断 —— 只把退出码当成功/失败。
  --------------------------------------------------------------------------- }
procedure RunInitialization;
var
  PsExe, TmpDir, AppDir, Script, Params, LogFile: String;
  ResultCode: Integer;
begin
  // powershell.exe 在系统目录的 WindowsPowerShell\v1.0 子目录下，
  // 不在系统目录根。写根目录下的 powershell.exe 会得到一个不存在的路径，
  // Exec 直接返回 False（实测：PROBE psexeExists=False，rc=2）。
  // 注意这里用 // 而不是花括号注释：花括号里再出现花括号会提前闭合。
  PsExe := ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe');
  TmpDir := ExpandConstant('{tmp}');
  AppDir := ExpandConstant('{app}');
  LogFile := ExpandConstant('{log}');

  if ShouldMigrate then
  begin
    Script := TmpDir + '\Migrate.ps1';
    Params := '-NoProfile -ExecutionPolicy Bypass -File "' + Script + '"'
            + ' -Root "' + DetectedOldRoot + '"'
            + ' -TargetRoot "' + AppDir + '"'
            + ' -Version "{#AppVersion}"';
    Log('DSHRUN=Migrate.ps1');
  end
  else
  begin
    Script := TmpDir + '\Install.ps1';
    Params := '-NoProfile -ExecutionPolicy Bypass -File "' + Script + '"'
            + ' -Root "' + AppDir + '"'
            + ' -Version "{#AppVersion}"';
    Log('DSHRUN=Install.ps1');
  end;

  Log('DSHRUNCMD=' + PsExe + ' ' + Params);

  if not FileExists(Script) then
  begin
    Log('DSHRUNRESULT=MISSING ' + Script);
    { 静默安装时绝不弹框 —— 那会让无人值守的安装永久挂起（实测）。
      失败信息已经在日志里，安装器会用非零退出码结束。 }
    if not WizardSilent then
      MsgBox(FmtMessage(CustomMessage('InstallFailed'), ['-1', LogFile]), mbError, MB_OK);
    Abort;
  end;

  if not Exec(PsExe, Params, AppDir, SW_HIDE, ewWaitUntilTerminated, ResultCode) then
  begin
    Log('DSHRUNRESULT=EXECFAILED');
    if not WizardSilent then
      MsgBox(FmtMessage(CustomMessage('InstallFailed'), ['-2', LogFile]), mbError, MB_OK);
    Abort;
  end;

  Log('DSHRUNRESULT=' + IntToStr(ResultCode));

  if ResultCode <> 0 then
  begin
    { 注意：这里的数组字面量不能以 [ 开头一行的形式出现 ——
      Inno 的解析器看到行首的 [ 会当成段落标签（Invalid section tag）。 }
    if not WizardSilent then
      MsgBox(FmtMessage(CustomMessage('InstallFailed'), [IntToStr(ResultCode), LogFile]), mbError, MB_OK);
    Abort;
  end;
end;

{ ---------------------------------------------------------------------------
  CurStepChanged —— 装完把自己复制成安装根下的 Install.exe。
  用户从安装根就能再次运行"修复 / 卸载"。
  这是 [Code] 里除三态检测外的**唯一**额外动作，纯机械。
  --------------------------------------------------------------------------- }
procedure CurStepChanged(CurStep: TSetupStep);
var
  SrcExe, DstExe: String;
begin
  if CurStep <> ssPostInstall then Exit;

  SrcExe := ExpandConstant('{srcexe}');
  DstExe := ExpandConstant('{app}\Install.exe');
  if (SrcExe = '') or (CompareText(SrcExe, DstExe) = 0) then Exit;

  if FileCopy(SrcExe, DstExe, True) then
    Log('DSHINSTALLERCOPY=OK ' + DstExe)
  else
    Log('DSHINSTALLERCOPY=FAILED ' + DstExe);

  { 装完立刻跑初始化（Install.ps1 或 Migrate.ps1），并**检查退出码**。
    不用 [Run] 是因为 Inno 的 [Run] 忽略被调程序的退出码 ——
    Install.ps1 失败时安装器仍会报告成功。 }
  RunInitialization;
end;
