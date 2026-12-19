using System;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text;

public static class AppContainerScratch {
    const string LabText = "AIMB CI LAB ONLY";
    const string OutsideText = "AIMB CI SIBLING ONLY";
    const uint SecurityCapabilitiesAttribute = 0x00020009;
    const uint ExtendedStartupInfoPresent = 0x00080000;
    const uint UnicodeEnvironment = 0x00000400;
    const uint CreateNoWindow = 0x08000000;
    const uint WaitObject0 = 0;
    const uint WaitTimeout = 258;
    const uint TokenQuery = 8;
    const int TokenElevation = 20;
    const int TokenIsAppContainer = 29;
    [StructLayout(LayoutKind.Sequential)]
    struct SecurityCaps {
        public IntPtr AppContainerSid, Capabilities;
        public uint CapabilityCount, Reserved;
    }
    [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
    struct StartupInfo {
        public int cb;
        public IntPtr reserved, desktop, title;
        public int x, y, xSize, ySize, xCountChars, yCountChars, fillAttribute, flags;
        public short showWindow, reserved2;
        public IntPtr reservedPtr, stdIn, stdOut, stdErr;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct StartupInfoEx {
        public StartupInfo startupInfo;
        public IntPtr attr;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct ProcessInfo {
        public IntPtr process, thread;
        public uint processId, threadId;
    }
    [DllImport("userenv.dll", CharSet=CharSet.Unicode)]
    static extern int CreateAppContainerProfile(string name,string display,string description,
                                                 IntPtr capabilities,uint capabilityCount,out IntPtr sid);
    [DllImport("userenv.dll", CharSet=CharSet.Unicode)]
    static extern int DeleteAppContainerProfile(string name);
    [DllImport("advapi32.dll")]
    static extern IntPtr FreeSid(IntPtr sid);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool InitializeProcThreadAttributeList(IntPtr list,int count,int flags,ref IntPtr size);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool UpdateProcThreadAttribute(IntPtr list,uint flags,IntPtr attribute,IntPtr value,
                                                IntPtr size,IntPtr previous,IntPtr returnedSize);
    [DllImport("kernel32.dll")]
    static extern void DeleteProcThreadAttributeList(IntPtr list);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern bool CreateProcess(string app,StringBuilder command,IntPtr processAttrs,IntPtr threadAttrs,
                                     bool inheritHandles,uint flags,IntPtr env,string cwd,
                                     ref StartupInfoEx info,out ProcessInfo proc);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern uint WaitForSingleObject(IntPtr h,uint ms);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool TerminateProcess(IntPtr process,uint code);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool GetExitCodeProcess(IntPtr process,out uint code);
    [DllImport("kernel32.dll")]
    static extern IntPtr GetCurrentProcess();
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool CloseHandle(IntPtr h);
    [DllImport("advapi32.dll", SetLastError=true)]
    static extern bool OpenProcessToken(IntPtr process,uint access,out IntPtr token);
    [DllImport("advapi32.dll", SetLastError=true)]
    static extern bool GetTokenInformation(IntPtr token,int kind,out uint value,uint length,out uint needed);

    static void Demand(bool ok,string label) {
        if (!ok) throw new Win32Exception(Marshal.GetLastWin32Error(), label);
    }
    static void CopyPayload(string payload,string lab) {
        string runtime=Path.Combine(lab,"runtime");
        Directory.CreateDirectory(runtime);
        foreach (string item in Directory.GetFiles(Path.Combine(payload,"runtime"))) {
            if ((File.GetAttributes(item)&FileAttributes.ReparsePoint)!=0)
                throw new InvalidOperationException("linked runtime file");
            File.Copy(item,Path.Combine(runtime,Path.GetFileName(item)));
        }
        string[] fixedFiles={ "appcontainer_scratch_probe.py" };
        foreach (string relative in fixedFiles) {
            string item=Path.Combine(payload,relative);
            string dst=Path.Combine(lab,relative);
            if ((File.GetAttributes(item)&FileAttributes.ReparsePoint)!=0)
                throw new InvalidOperationException("linked fixture");
            Directory.CreateDirectory(Path.GetDirectoryName(dst));
            File.Copy(item,dst);
        }
        Directory.CreateDirectory(Path.Combine(lab,"approved-report"));
    }

    static void GrantTreeRead(string directory,SecurityIdentifier sid) {
        foreach (string file in Directory.GetFiles(directory)) GrantRead(file,sid,false,FileSystemRights.ReadAndExecute);
        foreach (string sub in Directory.GetDirectories(directory)) {
            GrantRead(sub,sid,true,FileSystemRights.ReadAndExecute);
            GrantTreeRead(sub,sid);
        }
    }

    static void GrantOnlyOutput(string path,SecurityIdentifier sid) {
        DirectorySecurity acl=Directory.GetAccessControl(path);
        acl.AddAccessRule(new FileSystemAccessRule(sid,FileSystemRights.Modify,
            InheritanceFlags.ContainerInherit|InheritanceFlags.ObjectInherit,
            PropagationFlags.None,AccessControlType.Allow));
        Directory.SetAccessControl(path,acl);
    }

    static void GrantRead(string path,SecurityIdentifier sid,bool dir,FileSystemRights rights) {
        FileSystemAccessRule rule=new FileSystemAccessRule(
           sid,rights,AccessControlType.Allow);
        if (dir) {
            DirectorySecurity acl=Directory.GetAccessControl(path);
            acl.AddAccessRule(rule); Directory.SetAccessControl(path,acl);
        } else {
            FileSecurity acl=File.GetAccessControl(path);
            acl.AddAccessRule(rule); File.SetAccessControl(path,acl);
        }
    }

    static void RunChild(string lab,string child,IntPtr sid) {
        IntPtr list=IntPtr.Zero, caps=IntPtr.Zero, size=IntPtr.Zero, environment=IntPtr.Zero;
        bool listReady=false;
        ProcessInfo proc=new ProcessInfo();
        try {
            InitializeProcThreadAttributeList(IntPtr.Zero,1,0,ref size);
            if (size==IntPtr.Zero) throw new InvalidOperationException("attr sizing");
            list=Marshal.AllocHGlobal(size);
            Demand(InitializeProcThreadAttributeList(list,1,0,ref size),"attr init");
            listReady=true;
            SecurityCaps sc=new SecurityCaps();
            sc.AppContainerSid=sid;  // No network, device or other capabilities granted.
            caps=Marshal.AllocHGlobal(Marshal.SizeOf(typeof(SecurityCaps)));
            Marshal.StructureToPtr(sc,caps,false);
            Demand(UpdateProcThreadAttribute(list,0,new IntPtr(SecurityCapabilitiesAttribute),caps,
                        new IntPtr(Marshal.SizeOf(typeof(SecurityCaps))),IntPtr.Zero,IntPtr.Zero),"AppContainer attr");
            StartupInfoEx info=new StartupInfoEx();
            info.startupInfo.cb=Marshal.SizeOf(typeof(StartupInfoEx));
            info.attr=list;
            StringBuilder cmd=new StringBuilder("\""+child+"\" -I -B appcontainer_scratch_probe.py");
            string windows=Environment.GetFolderPath(Environment.SpecialFolder.Windows);
            string local=Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            string profile=Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            if (String.IsNullOrEmpty(local) || String.IsNullOrEmpty(profile) ||
                !Directory.Exists(local) ||
                !String.Equals(Path.GetFullPath(local),Path.GetFullPath(Path.Combine(profile,"AppData","Local")),
                               StringComparison.OrdinalIgnoreCase))
                throw new InvalidOperationException("disposable runner LocalAppData not verified");
            environment=Marshal.StringToHGlobalUni("GITHUB_ACTIONS=true\0LOCALAPPDATA="+local+
                           "\0RUNNER_ENVIRONMENT=github-hosted\0SystemRoot="+windows+
                           "\0TEMP="+Path.Combine(lab,"approved-report")+"\0TMP="+Path.Combine(lab,"approved-report")+
                           "\0WINDIR="+windows+"\0");
            Demand(CreateProcess(child,cmd,IntPtr.Zero,IntPtr.Zero,false,
                                 ExtendedStartupInfoPresent|CreateNoWindow|UnicodeEnvironment,
                                 environment,lab,ref info,out proc),"fixed child launch");
            uint waited=WaitForSingleObject(proc.process,30000);
            if (waited==WaitTimeout) {
                Demand(TerminateProcess(proc.process,40),"fixed child stop");
                if (WaitForSingleObject(proc.process,5000)!=WaitObject0)
                    throw new InvalidOperationException("child stop did not settle");
                throw new InvalidOperationException("fixed child timed out");
            }
            Demand(waited==WaitObject0,"fixed child wait");
            uint exit;
            Demand(GetExitCodeProcess(proc.process,out exit),"fixed child exit");
            if (exit==23)
                throw new InvalidOperationException("fixed child AppContainer confirmed; TokenIsElevated=1");
            if (exit==28)
                throw new InvalidOperationException("fixed child AppContainer confirmed; TokenIsElevated returned an unexpected value");
            if (exit>=1000 && exit<=66000)
                throw new InvalidOperationException("fixed child AppContainer confirmed; TokenElevation API failed, Win32="+(exit-1000));
            if (exit!=0) throw new InvalidOperationException("fixed child exit "+exit);
        } finally {
            if (proc.process!=IntPtr.Zero && WaitForSingleObject(proc.process,0)==WaitTimeout) {
                TerminateProcess(proc.process,41);
                WaitForSingleObject(proc.process,5000);
            }
            if (proc.thread!=IntPtr.Zero) CloseHandle(proc.thread);
            if (proc.process!=IntPtr.Zero) CloseHandle(proc.process);
            if (listReady) DeleteProcThreadAttributeList(list);
            if (list!=IntPtr.Zero) Marshal.FreeHGlobal(list);
            if (caps!=IntPtr.Zero) Marshal.FreeHGlobal(caps);
            if (environment!=IntPtr.Zero) Marshal.FreeHGlobal(environment);
        }
    }

    static bool ObserveParent() {
        IntPtr token;
        if (!OpenProcessToken(GetCurrentProcess(),TokenQuery,out token)) {
            Console.WriteLine("Parent token open failed, Win32="+Marshal.GetLastWin32Error());
            return false;
        }
        try {
            uint elevated, needed;
            if (!GetTokenInformation(token,TokenElevation,out elevated,4,out needed)) {
                Console.WriteLine("Parent TokenElevation API failed, Win32="+Marshal.GetLastWin32Error());
                return false;
            }
            Console.WriteLine("Parent TokenIsElevated="+elevated);
            return elevated<=1;
        } finally { CloseHandle(token); }
    }

    static bool OwnAppWriteAce(string directory,SecurityIdentifier scope) {
        DirectorySecurity acl=Directory.GetAccessControl(directory,AccessControlSections.Access);
        foreach (FileSystemAccessRule rule in acl.GetAccessRules(true,true,typeof(SecurityIdentifier))) {
            if (scope.Equals(rule.IdentityReference) && rule.AccessControlType==AccessControlType.Allow &&
                (rule.FileSystemRights&FileSystemRights.WriteData)!=0) return true;
        }
        return false;
    }
    static void InspectScratchComparison(string lab,SecurityIdentifier scope) {
        string outPath=Path.Combine(lab,"approved-report");
        string report=Path.Combine(outPath,"scratch-comparison.txt");
        if (!File.Exists(report) || new FileInfo(report).Length>512)
            throw new InvalidOperationException("scratch observations were not written");
        string[] lines=File.ReadAllLines(report);
        if (lines.Length!=5) throw new InvalidOperationException("scratch observation count");
        foreach (string line in lines) {
            if (line.Length>120 || !System.Text.RegularExpressions.Regex.IsMatch(line,@"^[A-Za-z0-9;= ]+$"))
                throw new InvalidOperationException("unexpected scratch observation label");
            Console.WriteLine(line);
        }
        if (lines[0]!="Synthetic sibling read denied; token standard AppContainer" ||
            lines[1]!="Direct LAB create read remove PASS" || lines[2]!="TemporaryDirectory created" ||
            !lines[3].StartsWith("TemporaryDirectory child file create DENIED") ||
            !lines[4].StartsWith("TemporaryDirectory own cleanup DENIED"))
            throw new InvalidOperationException("no reproduced differential under exact boundary");
        string childNameFile=Path.Combine(outPath,"temporary-child-name.txt");
        if (!File.Exists(childNameFile) || new FileInfo(childNameFile).Length>64)
            throw new InvalidOperationException("synthetic child name unavailable");
        string relative=File.ReadAllText(childNameFile);
        if (!System.Text.RegularExpressions.Regex.IsMatch(relative,@"^synthetic-child-[a-z0-9_]{8}$"))
            throw new InvalidOperationException("unexpected temporary child name");
        string child=Path.Combine(outPath,relative);
        if (!Directory.Exists(child) || (File.GetAttributes(child)&FileAttributes.ReparsePoint)!=0)
            throw new InvalidOperationException("synthetic child cannot be inspected safely");
        bool rootAce, childAce;
        try {
            rootAce=OwnAppWriteAce(outPath,scope);
            childAce=OwnAppWriteAce(child,scope);
        } catch (UnauthorizedAccessException) {
            throw new InvalidOperationException("differential reproduced but read-only DACL proof unavailable");
        }
        Console.WriteLine("AppContainer SID write ACE: LAB scratch="+(rootAce?"present":"absent")+
                          "; tempfile child="+(childAce?"present":"absent"));
        if (!rootAce || childAce) throw new InvalidOperationException("differential reason remains inconclusive");
    }

    static int Stage() {
        string unique=Guid.NewGuid().ToString("N");
        string baseDir=Path.Combine(Path.GetTempPath(),"aimb-appcontainer-"+unique);
        string lab=Path.Combine(baseDir,"lab");
        string name="AimbCiSmoke"+unique;
        string child=Path.Combine(lab,"runtime","python.exe");
        string outside=Path.Combine(baseDir,"outside-fixture.txt");
        IntPtr sid=IntPtr.Zero;
        bool created=false, ok=false, cleaned=true;
        try {
            bool parentObserved=ObserveParent();
            Directory.CreateDirectory(lab);
            string payload=Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"payload");
            CopyPayload(payload,lab);
            string allowed=Path.Combine(lab,"allowed-fixture.txt");
            File.WriteAllText(allowed,LabText);
            File.WriteAllText(outside,OutsideText);
            // The ordinary operator can read both synthetic files. The sibling ACL grants no app SID.
            FileSecurity sealedOutside=new FileSecurity();
            sealedOutside.SetAccessRuleProtection(true,false);
            SecurityIdentifier operatorSid=WindowsIdentity.GetCurrent().User;
            sealedOutside.AddAccessRule(new FileSystemAccessRule(operatorSid,FileSystemRights.FullControl,AccessControlType.Allow));
            File.SetAccessControl(outside,sealedOutside);
            if (File.ReadAllText(allowed)!=LabText || File.ReadAllText(outside)!=OutsideText)
                throw new InvalidOperationException("fixture baseline");
            int hr=CreateAppContainerProfile(name,name,"Disposable AIMB CI smoke",IntPtr.Zero,0,out sid);
            if (hr!=0 || sid==IntPtr.Zero) throw new InvalidOperationException("profile creation HRESULT 0x"+hr.ToString("X8"));
            created=true;
            SecurityIdentifier scope=new SecurityIdentifier(sid);
            GrantRead(baseDir,scope,true,FileSystemRights.Traverse);
            GrantRead(lab,scope,true,FileSystemRights.ReadAndExecute);
            GrantTreeRead(lab,scope);
            GrantOnlyOutput(Path.Combine(lab,"approved-report"),scope);
            GrantRead(allowed,scope,false,FileSystemRights.Read);
            RunChild(lab,child,sid);
            if (!parentObserved) throw new InvalidOperationException("parent token state not proved");
            InspectScratchComparison(lab,scope);
            ok=true;
        } catch (Exception ex) {
            string reason=Path.Combine(lab,"approved-report","synthetic-hold.txt");
            if (File.Exists(reason) && new FileInfo(reason).Length<=160) {
                string note=File.ReadAllText(reason);
                if (System.Text.RegularExpressions.Regex.IsMatch(note,@"^[A-Za-z0-9 ():= -]+$"))
                    Console.Error.WriteLine("Python fixture HOLD stage: "+note);
            }
            Win32Exception win32=ex as Win32Exception;
            Console.Error.WriteLine("HOLD: "+ex.GetType().Name+": "+ex.Message
                                    +(win32==null?"":"; Win32="+win32.NativeErrorCode));
        } finally {
            if (created) {
                int hr=DeleteAppContainerProfile(name);
                if (hr!=0) { Console.Error.WriteLine("HOLD: profile cleanup HRESULT 0x"+hr.ToString("X8")); cleaned=false; }
                else Console.WriteLine("Temporary AppContainer profile removed.");
            }
            if (sid!=IntPtr.Zero) FreeSid(sid);
            try { if (Directory.Exists(baseDir)) Directory.Delete(baseDir,true); }
            catch (Exception) { Console.Error.WriteLine("HOLD: synthetic folder cleanup"); cleaned=false; }
        }
        if (!ok || !cleaned) return 2;
        Console.WriteLine("Scratch differential confirmed without permission edits; temporary profile and fixture removed.");
        return 0;
    }

    public static int Main(string[] args) {
        if (args.Length!=0 || Environment.GetEnvironmentVariable("GITHUB_ACTIONS")!="true" ||
           Environment.GetEnvironmentVariable("RUNNER_ENVIRONMENT")!="github-hosted")
            return 2;
        return Stage();
    }
}
