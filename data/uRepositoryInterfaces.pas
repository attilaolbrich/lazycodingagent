unit uRepositoryInterfaces;

{$mode ObjFPC}{$H+}

interface

uses
  SysUtils, uAgentTypes;

type
  IAppSettingsRepository = interface
    ['{A4B8C2E1-7F3D-4A91-9E2B-1C0D5E6F7081}']
    function TryGet(const AKey: string; out AValue: string): Boolean;
    procedure SetString(const AKey, AValue: string);
  end;

  TRegistryWorkspaceRow = record
    Id: string;
    DisplayName: string;
    FolderPath: string;
    LastSessionId: string;
    SortOrder: Integer;
  end;
  TRegistryWorkspaceRows = array of TRegistryWorkspaceRow;

  IWorkspaceRegistryRepository = interface
    ['{B1C2D3E4-F5A6-4789-ABCD-EF0123456789}']
    procedure LoadAll(out ARows: TRegistryWorkspaceRows; out AActiveWorkspaceId: string);
    procedure SaveAll(const ARows: TRegistryWorkspaceRows; const AActiveWorkspaceId: string);
  end;

  TLlmProviderRow = record
    ProviderOrd: Integer;
    ApiKey: string;
    BaseUrl: string;
  end;
  TLlmProviderRows = array of TLlmProviderRow;

  TSavedModelRow = record
    ProviderOrd: Integer;
    Seq: Integer;
    ModelId: string;
    DisplayName: string;
  end;
  TSavedModelRows = array of TSavedModelRow;

  ILlmSettingsRepository = interface
    ['{C2D3E4F5-A6B7-4890-BCDE-F12345678901}']
    procedure LoadProviders(out ARows: TLlmProviderRows);
    procedure SaveProviders(const ARows: TLlmProviderRows);
    procedure LoadModels(out ARows: TSavedModelRows);
    procedure SaveModels(const ARows: TSavedModelRows);
  end;

  TPanelLayoutRow = record
    PanelOrd: Integer;
    Visible: Boolean;
    Floating: Boolean;
    LeftPos: Integer;
    TopPos: Integer;
    Width: Integer;
    Height: Integer;
    DockedHeight: Integer;
  end;
  TPanelLayoutRows = array of TPanelLayoutRow;

  IPanelLayoutRepository = interface
    ['{D3E4F5A6-B7C8-4901-CDEF-123456789012}']
    procedure LoadAll(out ARows: TPanelLayoutRows);
    procedure SaveAll(const ARows: TPanelLayoutRows);
  end;

  TWebSearchConnectionRow = record
    Id: string;
    Name: string;
    Provider: string;
    Enabled: Boolean;
    Priority: Integer;
    TimeoutMs: Integer;
    InstanceUrl: string;
    TavilySearchDepth: string;
    CustomHeaderName: string;
    CustomHeaderValue: string;
    ApiKey: string;
  end;
  TWebSearchConnectionRows = array of TWebSearchConnectionRow;

  IWebSearchRepository = interface
    ['{E4F5A6B7-C8D9-4012-DEF0-234567890123}']
    procedure LoadConnections(out ARows: TWebSearchConnectionRows);
    procedure SaveConnections(const ARows: TWebSearchConnectionRows);
  end;

  IBrowserReadRepository = interface
    ['{F5A6B7C8-D9E0-4123-EF01-345678901234}']
    function LoadExecutablePath: string;
    procedure SaveExecutablePath(const APath: string);
    function LoadMaxConcurrent: Integer;
    procedure SaveMaxConcurrent(AValue: Integer);
    function LoadMaxSessions: Integer;
    procedure SaveMaxSessions(AValue: Integer);
    function LoadIdleTimeoutMs: Integer;
    procedure SaveIdleTimeoutMs(AValue: Integer);
  end;

  TMcpConnectionRow = record
    Id: string;
    Name: string;
    Enabled: Boolean;
    Transport: string;
    Url: string;
    BearerToken: string;
    Command: string;
    ArgsJson: string;
    WorkingDir: string;
    TimeoutMs: Integer;
  end;
  TMcpConnectionRows = array of TMcpConnectionRow;

  IMcpRepository = interface
    ['{A1B2C3D4-E5F6-4012-A1B2-C3D4E5F60718}']
    procedure LoadConnections(out ARows: TMcpConnectionRows);
    procedure SaveConnections(const ARows: TMcpConnectionRows);
  end;

  TChatSessionRow = record
    Id: string;
    Title: string;
    CreatedAt: string;
    ModifiedAt: string;
    ArchivedAt: string;
    Archived: Boolean;
    AllowModifyOutside: Boolean;
    AllowBrowserLocalhost: Boolean;
    AllowBrowserInteractive: Boolean;
    AllowBrowserSensitive: Boolean;
  end;
  TChatSessionRows = array of TChatSessionRow;

  TSyntaxSchemeRow = record
    Id: string;
    Name: string;
    JsonBody: string;
    UpdatedAt: string;
    BuiltIn: Boolean;
  end;
  TSyntaxSchemeRows = array of TSyntaxSchemeRow;

  ISyntaxSchemeRepository = interface
    ['{C8F02B17-6A44-4E29-B1D0-5A7C3E9F2408}']
    procedure LoadAll(out ARows: TSyntaxSchemeRows);
    procedure Upsert(const ARow: TSyntaxSchemeRow);
    function DeleteCustom(const AId: string; out AError: string): Boolean;
  end;

  IChatSessionRepository = interface
    ['{B7E1A9C4-2D55-4F0A-9C31-6E8A0B4D17F2}']
    procedure ListSessions(out ARows: TChatSessionRows);
    function FindSession(const ASessionId: string; out ARow: TChatSessionRow): Boolean;
    procedure UpsertSession(const ARow: TChatSessionRow);
    procedure DeleteSession(const ASessionId: string);
    procedure DeleteAllSessions;
    procedure LoadMessages(const ASessionId: string; out AMessages: TChatMessageArray);
    procedure ReplaceMessages(const ASessionId: string; const AMessages: TChatMessageArray);
    function GetPref(const AKey: string): string;
    procedure SetPref(const AKey, AValue: string);
  end;

  TTraceEntryRow = record
    Seq: Integer;
    Kind: string;
    CreatedAt: string;
    SummaryText: string;
    PayloadText: string;
    ToolName: string;
    ToolArgsJson: string;
    ToolOutputJson: string;
    ToolSuccess: Boolean;
    Step: Integer;
    MaxSteps: Integer;
  end;
  TTraceEntryRows = array of TTraceEntryRow;

  IExecutionTraceRepository = interface
    ['{D1A4E6B8-0C72-4F55-8A19-3B6D7E2C9041}']
    function StartTrace(const ASessionId: string): string;
    procedure AppendEntry(const ATraceId: string; const AEntry: TTraceEntryRow);
    procedure LoadEntries(const ATraceId: string; out ARows: TTraceEntryRows);
    function FindTrace(const ATraceId: string; out ASessionId, ACreatedAt: string): Boolean;
    procedure DeleteTrace(const ATraceId: string);
    function LatestTraceId(const ASessionId: string): string;
  end;

implementation

end.
