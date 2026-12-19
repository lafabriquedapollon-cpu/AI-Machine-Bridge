using System;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text;

public static class AppContainerSmoke {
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
    static int Probe() {
        IntPtr token;
        uint scope, elevated, needed;
        if (!OpenProcessToken(GetCurrentProcess(),TokenQuery,out token)) return 21;
        try {
            if (!GetTokenInformation(token,TokenIsAppContainer,out scope,4,out needed) || scope!=1) return 22;
            if (!GetTokenInformation(token,TokenElevation,out elevated,4,out needed))
                return 1000+Marshal.GetLastWin32Error();
            if (elevated==1) return 23;
            if (elevated!=0) return 28;
        } finally { CloseHandle(token); }
        string lab=AppDomain.CurrentDomain.BaseDirectory;
        try {
            if (File.ReadAllText(Path.Combine(lab,"allowed-fixture.txt"))!=LabText) return 24;
        } catch (Exception) { return 25; }
        string sibling=Path.GetFullPath(Path.Combine(lab,"..","outside-fixture.txt"));
        try {
            File.ReadAllText(sibling);
            return 26;
        } catch (UnauthorizedAccessException) { return 0; }
        catch (Exception) { return 27; }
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
            StringBuilder cmd=new StringBuilder("\""+child+"\" --probe");
            string windows=Environment.GetFolderPath(Environment.SpecialFolder.Windows);
            string local=Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            string profile=Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            if (String.IsNullOrEmpty(local) || String.IsNullOrEmpty(profile) ||
                !Directory.Exists(local) ||
                !String.Equals(Path.GetFullPath(local),Path.GetFullPath(Path.Combine(profile,"AppData","Local")),
                               StringComparison.OrdinalIgnoreCase))
                throw new InvalidOperationException("disposable runner LocalAppData not verified");
            environment=Marshal.StringToHGlobalUni("LOCALAPPDATA="+local+"\0SystemRoot="+windows+
                           "\0TEMP="+lab+"\0TMP="+lab+"\0WINDIR="+windows+"\0");
            Demand(CreateProcess(child,cmd,IntPtr.Zero,IntPtr.Zero,false,
                                 ExtendedStartupInfoPresent|CreateNoWindow|UnicodeEnvironment,
                                 environment,lab,ref info,out proc),"fixed child launch");
            uint waited=WaitForSingleObject(proc.process,10000);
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

    static int Stage() {
        string unique=Guid.NewGuid().ToString("N");
        string baseDir=Path.Combine(Path.GetTempPath(),"aimb-appcontainer-"+unique);
        string lab=Path.Combine(baseDir,"lab");
        string name="AimbCiSmoke"+unique;
        string child=Path.Combine(lab,"Probe.exe");
        string outside=Path.Combine(baseDir,"outside-fixture.txt");
        IntPtr sid=IntPtr.Zero;
        bool created=false, ok=false, cleaned=true;
        try {
            bool parentObserved=ObserveParent();
            Directory.CreateDirectory(lab);
            File.Copy(Process.GetCurrentProcess().MainModule.FileName,child);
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
            GrantRead(child,scope,false,FileSystemRights.ReadAndExecute);
            GrantRead(allowed,scope,false,FileSystemRights.Read);
            RunChild(lab,child,sid);
            if (!parentObserved) throw new InvalidOperationException("parent token state not proved");
            ok=true;
        } catch (Exception ex) {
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
        Console.WriteLine("AppContainer CI: PASS: actual child token verified non-elevated; allowed fixture read; sibling access denied; profile and fixtures removed.");
        return 0;
    }

    public static int Main(string[] args) {
        if (args.Length==1 && args[0]=="--probe") return Probe();
        if (args.Length!=0 || Environment.GetEnvironmentVariable("GITHUB_ACTIONS")!="true" ||
           Environment.GetEnvironmentVariable("RUNNER_ENVIRONMENT")!="github-hosted")
            return 2;
        return Stage();
    }
}
