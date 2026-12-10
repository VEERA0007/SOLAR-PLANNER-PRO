Set fso = CreateObject("Scripting.FileSystemObject")
Set shell = CreateObject("WScript.Shell")
serverDir = fso.GetParentFolderName(WScript.ScriptFullName)
shell.CurrentDirectory = serverDir
' Ensure dependencies including exceljs are installed before starting silently
If Not fso.FolderExists(serverDir & "\node_modules\exceljs") Then
  shell.Run "cmd.exe /c npm install >> server-background.log 2>&1", 0, True
End If
' Launch the server silently in the background (window style 0 = hidden)
shell.Run "cmd.exe /c npm start >> server-background.log 2>&1", 0, False
