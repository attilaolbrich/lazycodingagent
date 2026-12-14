unit uRepositoryInterfaces;

{$mode ObjFPC}{$H+}

interface

uses
  SysUtils, Classes, uAgentTypes;

type
  IAppSettingsRepository = interface
    ['{A4B8C2E1-7F3D-4A91-9E2B-1C0D5E6F7081}']
    function TryGet(const AKey: string; out AValue: string): Boolean;
    procedure SetString(const AKey, AValue: string);
    procedure DeleteKey(const AKey: string);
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
    AgentRoleId: string;
    Stage: string;
    PlanRevision: Integer;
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

  TExecutionTaskRow = record
    PlanId: string;
    TaskId: string;
    DisplayOrder: Integer;
    Title: string;
    Status: string;
    DependsOnJson: string;
    ApprovalStatus: string;
    EvidenceTraceId: string;
    VerificationPassed: Boolean;
    Blocker: string;
  end;
  TExecutionTaskRows = array of TExecutionTaskRow;

  IExecutionPlanRepository = interface
    ['{E2B5C7D9-1A83-4C66-9B20-4C7E8F3D0152}']
    procedure UpsertPlan(const AId, ATitle, AMarkdownDir: string);
    procedure ListPlans(AIds, ATitles: TStringList);
    procedure UpsertTask(const ATask: TExecutionTaskRow);
    procedure ListTasks(const APlanId: string; out ATasks: TExecutionTaskRows);
    function MarkCompleted(const APlanId, ATaskId: string): Boolean;
    procedure SetStatus(const APlanId, ATaskId, AStatus, ABlocker: string);
    procedure SetVerification(const APlanId, ATaskId: string; APassed: Boolean);
    procedure SetApproval(const APlanId, ATaskId, AApproval: string);
    procedure SetEvidence(const APlanId, ATaskId, ATraceId: string);
    function NextEligibleTaskId(const APlanId: string): string;
    procedure ReconcileAfterRestart(const APlanId: string);
    procedure DeletePlan(const APlanId: string);
    function PlanRevision(const APlanId: string): Integer;
  end;

  TKnowledgeChunkRow = record
    Id: string;
    DocumentId: string;
    ChunkIndex: Integer;
    Text: string;
    LocDetail: string;
    ContentHash: string;
  end;
  TKnowledgeChunkRows = array of TKnowledgeChunkRow;

  TKnowledgeHit = record
    SourceId: string;
    DocumentId: string;
    ChunkId: string;
    Title: string;
    Loc: string;
    Excerpt: string;
    ContentHash: string;
    Score: Single;
  end;
  TKnowledgeHits = array of TKnowledgeHit;

  TEmbeddingBlob = array of Byte;

  TIngestJobRow = record
    Id: string;
    SourceId: string;
    Status: string;
    ErrorMessage: string;
    Cancelled: Boolean;
  end;

  TIngestRequest = record
    WorkspaceRoot: string;
    Kind: string;
    Locator: string;
    Text: string;
    Title: string;
    Depth: Integer;
    BaseUrl: string;
    Email: string;
    Token: string;
  end;

  IKnowledgeStore = interface
    ['{A4D7E9F1-3C05-4E88-BD42-6E90A15F2374}']
    procedure BeginWrite;
    procedure CommitWrite;
    procedure RollbackWrite;
    procedure UpsertSource(const AId, AKind, AUri, AConfigJson: string);
    function FindDocumentByLoc(const ASourceId, ALoc: string;
      out ADocumentId, AContentHash: string): Boolean;
    procedure UpsertDocument(const AId, ASourceId, ATitle, ALoc, AContentHash: string);
    procedure ListSources(AIds, AKinds, AUris: TStringList);
    procedure DeleteSource(const ASourceId: string);
    procedure HideSource(const ASourceId: string);
    function GetSourceConfig(const ASourceId: string; out AConfigJson: string): Boolean;
    procedure ListDocuments(const ASourceId: string; AIds, ATitles, ALocs: TStringList);
    function FindDocument(const ADocumentId: string; out ATitle, ALoc: string): Boolean;
    procedure ListChunks(const ADocumentId: string; out AChunks: TKnowledgeChunkRows);
    function UpsertChunk(const AChunk: TKnowledgeChunkRow): string;
    procedure DeleteChunk(const AChunkId: string);
    procedure DeleteEmbeddingsForChunk(const AChunkId: string);
    function GetEmbedding(const AChunkId: string; out AModelId: string;
      out ADim, ANormalized: Integer; out ABlob: TEmbeddingBlob): Boolean;
    procedure UpsertEmbedding(const AChunkId, AModelId: string;
      ADim, ANormalized: Integer; const ABlob: TEmbeddingBlob);
    procedure InsertJob(const AJob: TIngestJobRow);
    procedure UpdateJob(const AJob: TIngestJobRow);
    function GetJob(const AJobId: string; out AJob: TIngestJobRow): Boolean;
  end;

  IKnowledgeIngest = interface
    ['{F3C6D8E0-2B94-4D77-AC31-5D8F904E1263}']
    function Start(const AWorkspaceId: string; const AReq: TIngestRequest): string;
    procedure RequestCancel(const AWorkspaceId, AJobId: string);
    function GetJob(const AWorkspaceId, AJobId: string; out AJob: TIngestJobRow): Boolean;
  end;

  TKnowledgeExcerpt = record
    Hit: TKnowledgeHit;
    Untrusted: Boolean;
  end;
  TKnowledgeExcerpts = array of TKnowledgeExcerpt;

  { ListSources: caller creates and frees AIds, AKinds, and AUris.
    The backend clears them, then appends one row per source. }
  IKnowledgeBackend = interface
    ['{D7A012C4-6F38-41BB-E075-91C3D48256A7}']
    procedure Search(const AWorkspaceId, AQuery: string; ATopK: Integer;
      out AHits: TKnowledgeExcerpts; out AError: string);
    function GetDocumentText(const AWorkspaceId, ADocumentId: string;
      out AText, ATitle, ALoc, AError: string): Boolean;
    procedure ListSources(const AWorkspaceId: string; out AIds, AKinds, AUris: TStringList);
  end;

  TBrainMemory = record
    Id: string;
    Scope: string;
    MemType: string;
    Body: string;
    EvidenceTraceId: string;
    Confidence: Double;
    Status: string;
    SupersedesId: string;
    CreatedAt: string;
    UpdatedAt: string;
  end;
  TBrainMemories = array of TBrainMemory;

  IBrainMemoryRepository = interface
    ['{A9C4E1D2-5B70-4F18-8C33-0D6E7A91B245}']
    function Add(const AMemory: TBrainMemory; out AError: string): Boolean;
    procedure ListByStatus(const AStatus: string; out ARows: TBrainMemories);
    function SetStatus(const AId, AStatus: string; out AError: string): Boolean;
    function UpdateBody(const AId, ABody: string; out AError: string): Boolean;
    function Supersede(const AOldId, ANewId: string; out AError: string): Boolean;
    procedure Delete(const AId: string);
    function ContainsId(const AId: string): Boolean;
  end;

  IBrainBackend = interface
    ['{C2F567B9-1483-4600-D5CA-E61729D7ABFC}']
    function Add(const AWorkspaceId: string; const AMemory: TBrainMemory;
      out AError: string): Boolean;
    procedure List(const AWorkspaceId, AScope, AStatus: string; out ARows: TBrainMemories);
    function SetStatus(const AWorkspaceId, AId, AStatus: string; out AError: string): Boolean;
    function UpdateBody(const AWorkspaceId, AId, ABody: string; out AError: string): Boolean;
    function Supersede(const AWorkspaceId, AOldId, ANewId: string; out AError: string): Boolean;
    procedure Delete(const AWorkspaceId, AId: string);
  end;

  TAgentRoleRow = record
    Id: string;
    Name: string;
    Instructions: string;
    ModelId: string;
    ToolsJson: string;
    AllowWrite: Boolean;
    MaxSteps: Integer;
    MaxRetries: Integer;
  end;
  TAgentRoleRows = array of TAgentRoleRow;

  IAgentRoleRepository = interface
    ['{E8B123D5-7049-42CC-F186-A2D4E59367B8}']
    procedure Upsert(const ARole: TAgentRoleRow);
    function Find(const AId: string; out ARole: TAgentRoleRow): Boolean;
    procedure ListRoles(out ARoles: TAgentRoleRows);
    function ToolAllowed(const ARoleId, AToolName: string): Boolean;
  end;

  TWorkflowArtifact = record
    Id: string;
    PlanId: string;
    TaskId: string;
    Stage: string;
    Body: string;
    TraceId: string;
    CreatedAt: string;
  end;
  TWorkflowArtifactRows = array of TWorkflowArtifact;

  IWorkflowArtifactRepository = interface
    ['{F9C234E6-8150-43DD-A297-B3E5F6A478C9}']
    function Add(const AItem: TWorkflowArtifact; out AError: string): Boolean;
    procedure ListForTask(const APlanId, ATaskId: string; out AItems: TWorkflowArtifactRows);
    function Latest(const APlanId, ATaskId, AStage: string; out AItem: TWorkflowArtifact): Boolean;
  end;

implementation

end.
