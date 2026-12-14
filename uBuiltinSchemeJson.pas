unit uBuiltinSchemeJson;

{$mode ObjFPC}{$H+}

interface

uses
  SysUtils;

function BuiltinSchemeJson: string;

implementation

function BuiltinSchemeJson: string;
begin
  Result :=
    '{' + LineEnding +
    '  "name": "Generic C-like",' + LineEnding +
    '  "tokenColors": [' + LineEnding +
    '    { "scope": "comment", "settings": { "foreground": "#6A9955" } },' + LineEnding +
    '    { "scope": "keyword", "settings": { "foreground": "#569CD6", "fontStyle": "bold" } },' + LineEnding +
    '    { "scope": "string", "settings": { "foreground": "#CE9178" } },' + LineEnding +
    '    { "scope": "constant.numeric", "settings": { "foreground": "#B5CEA8" } },' + LineEnding +
    '    { "scope": "operator", "settings": { "foreground": "#D4D4D4" } },' + LineEnding +
    '    { "scope": "source", "settings": { "foreground": "#D4D4D4" } }' + LineEnding +
    '  ]' + LineEnding +
    '}';
end;

end.