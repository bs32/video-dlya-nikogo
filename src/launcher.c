/* Native x64 launcher. No external CRT or libraries beyond Windows APIs.
   Embedded PowerShell payload is generated from the PowerShell source at build time. */
#define WIN __declspec(dllimport)
typedef unsigned short wchar_t;
typedef unsigned long DWORD;
typedef int BOOL;
typedef void *HANDLE;
typedef const wchar_t *LPCWSTR;
typedef wchar_t *LPWSTR;
typedef unsigned short WORD;
typedef unsigned char BYTE;
typedef unsigned long long U64;
typedef struct { DWORD cb; LPWSTR lpReserved,lpDesktop,lpTitle; DWORD dwX,dwY,dwXSize,dwYSize,dwXCountChars,dwYCountChars,dwFillAttribute,dwFlags; WORD wShowWindow,cbReserved2; BYTE *lpReserved2; HANDLE hStdInput,hStdOutput,hStdError; } STARTUPINFOW;
typedef struct { HANDLE hProcess,hThread; DWORD dwProcessId,dwThreadId; } PROCESS_INFORMATION;
WIN DWORD GetModuleFileNameW(HANDLE,LPWSTR,DWORD);
WIN DWORD GetTempPathW(DWORD,LPWSTR);
WIN DWORD GetSystemDirectoryW(LPWSTR,DWORD);
WIN DWORD GetCurrentProcessId(void);
WIN U64 GetTickCount64(void);
WIN BOOL CreateDirectoryW(LPCWSTR,void*);
WIN BOOL RemoveDirectoryW(LPCWSTR);
WIN HANDLE CreateFileW(LPCWSTR,DWORD,DWORD,void*,DWORD,DWORD,HANDLE);
WIN BOOL WriteFile(HANDLE,const void*,DWORD,DWORD*,void*);
WIN BOOL CloseHandle(HANDLE);
WIN BOOL DeleteFileW(LPCWSTR);
WIN BOOL SetEnvironmentVariableW(LPCWSTR,LPCWSTR);
WIN BOOL CreateProcessW(LPCWSTR,LPWSTR,void*,void*,BOOL,DWORD,void*,LPCWSTR,STARTUPINFOW*,PROCESS_INFORMATION*);
WIN DWORD WaitForSingleObject(HANDLE,DWORD);
WIN BOOL GetExitCodeProcess(HANDLE,DWORD*);
WIN LPCWSTR GetCommandLineW(void);
WIN void ExitProcess(DWORD);
WIN int MessageBoxW(HANDLE,LPCWSTR,LPCWSTR,unsigned int);
#include "payload.h"
#define CAP 32768
static wchar_t home[CAP], temp[CAP], dir[CAP], script[CAP], ps[CAP], cmd[CAP];
static STARTUPINFOW si;
static PROCESS_INFORMATION pi;
static int created_dir, created_script;
static unsigned len(LPCWSTR s) { unsigned i=0; while(s[i]) ++i; return i; }
static int append(LPWSTR dst,LPCWSTR src) { unsigned a=len(dst), b=len(src),i; if(a+b>=CAP)return 0; for(i=0;i<=b;++i)dst[a+i]=src[i]; return 1; }
static int hex(LPWSTR dst,U64 n) { wchar_t tmp[17]; unsigned i; for(i=0;i<16;++i) tmp[15-i]=L"0123456789abcdef"[(n>>(i*4))&15]; tmp[16]=0; return append(dst,tmp); }
static void cleanup(void){ if(created_script) DeleteFileW(script); if(created_dir) RemoveDirectoryW(dir); }
static void fail(LPCWSTR s){ cleanup(); MessageBoxW(0,s,L"Video dlya nikogo",0x10); ExitProcess(1); }
static LPCWSTR args(void){ LPCWSTR p=GetCommandLineW(); if(*p==L'"'){++p;while(*p&&*p!=L'"')++p;if(*p)++p;}else{while(*p&&*p!=L' '&&*p!=L'\t')++p;} while(*p==L' '||*p==L'\t')++p;return p; }
static int equal(LPCWSTR a,LPCWSTR b){ while(*a&&*a==*b){++a;++b;} return *a==*b; }
void mainCRTStartup(void){
    DWORD n, written=0, code=1; unsigned i; HANDLE f;
    /* CI smoke check: no installer launch, no network, no disk modifications. */
    if(equal(args(),L"--self-check")) ExitProcess(sizeof(payload)>1000 && payload[0]==0xef && payload[1]==0xbb && payload[2]==0xbf ? 0 : 1);
    n=GetModuleFileNameW(0,home,CAP); if(!n||n>=CAP)fail(L"Cannot determine EXE directory.");
    while(n&&home[n-1]!=L'\\')--n; if(!n)fail(L"Invalid EXE path."); home[n]=0;
    n=GetTempPathW(CAP,temp); if(!n||n>=CAP)fail(L"Cannot locate TEMP.");
    for(i=0;i<32;++i){ dir[0]=0; if(!append(dir,temp)||!append(dir,L"VideoDlyaNikogo-")||!hex(dir,GetCurrentProcessId())||!append(dir,L"-")||!hex(dir,GetTickCount64()+i))fail(L"TEMP path too long."); if(CreateDirectoryW(dir,0)){created_dir=1;break;} }
    if(!created_dir)fail(L"Cannot create a temporary directory.");
    if(!append(script,dir)||!append(script,L"\\Video.ps1"))fail(L"Script path too long.");
    f=CreateFileW(script,0x40000000,0,0,1,0x80,0); if(f==(HANDLE)(long long)-1)fail(L"Cannot extract embedded installer."); created_script=1;
    if(!WriteFile(f,payload,(DWORD)sizeof(payload),&written,0)||written!=sizeof(payload)){CloseHandle(f);fail(L"Cannot write embedded installer.");} CloseHandle(f);
    if(!SetEnvironmentVariableW(L"VIDEO_PORTABLE_HOME",home))fail(L"Cannot set portable directory.");
    n=GetSystemDirectoryW(ps,CAP); if(!n||n>=CAP||!append(ps,L"\\WindowsPowerShell\\v1.0\\powershell.exe"))fail(L"Windows PowerShell not found.");
    if(!append(cmd,L"\"")||!append(cmd,ps)||!append(cmd,L"\" -NoProfile -STA -ExecutionPolicy Bypass -File \"")||!append(cmd,script)||!append(cmd,L"\" "))fail(L"Command line too long.");
    si.cb=sizeof(si);
    if(!CreateProcessW(ps,cmd,0,0,0,0x08000000,0,home,&si,&pi))fail(L"Cannot start Windows PowerShell 5.1.");
    CloseHandle(pi.hThread); WaitForSingleObject(pi.hProcess,0xffffffff); GetExitCodeProcess(pi.hProcess,&code); CloseHandle(pi.hProcess); cleanup();
    if(code) MessageBoxW(0,L"Application exited with an error. Run src/Video.ps1 in PowerShell to diagnose.",L"Video dlya nikogo",0x30);
    ExitProcess(code);
}
