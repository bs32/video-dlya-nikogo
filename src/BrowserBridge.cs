using System;
using System.IO;
using System.IO.Pipes;
using System.IO.Compression;
using System.Collections.Generic;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using Microsoft.Win32;

namespace VideoBridge {
 public sealed class BrowserCookie {
  public string domain {get;set;} public string name {get;set;} public string value {get;set;} public string path {get;set;}
  public bool secure {get;set;} public bool httpOnly {get;set;} public bool hostOnly {get;set;} public double? expirationDate {get;set;}
 }
 public sealed class Session {
  public int version {get;set;} public string action {get;set;} public string url {get;set;} public string title {get;set;}
  public BrowserCookie[] cookies {get;set;} public DateTime ReceivedUtc {get;set;}
 }
 public static class Protocol {
  public const string Host="org.logseer.video";
  public const string FirefoxId="video-dlya-nikogo@logseer.local";
  public const string ChromeId="jckanmfdjcpkccecopjnpclnagclkebd";
  public const int Limit=1024*1024;
  public static JavaScriptSerializer Json(){return new JavaScriptSerializer{MaxJsonLength=Limit,RecursionLimit=20};}
  static string Field(string value,int length,bool empty){if(value==null)value="";if(value.Length>length||(!empty&&value.Length==0)||value.IndexOfAny(new[]{'\r','\n','\t','\0'})>=0)throw new InvalidDataException("Invalid session field.");return value;}
  public static bool DomainMatches(string host,string domain){domain=(domain??"").TrimStart('.').ToLowerInvariant();return domain.Length>0&&(host==domain||host.EndsWith("."+domain,StringComparison.Ordinal));}
  public static Session Parse(string json){
   if(Encoding.UTF8.GetByteCount(json)>Limit)throw new InvalidDataException("Message too large.");
   var s=Json().Deserialize<Session>(json);
   if(s==null||s.version!=1||(s.action!="session"&&s.action!="ping"))throw new InvalidDataException("Unsupported message.");
   if(s.action=="ping")return s;
   Uri uri;if(!Uri.TryCreate(s.url,UriKind.Absolute,out uri)||uri.Scheme!="https"||uri.UserInfo.Length!=0||String.IsNullOrEmpty(uri.Host))throw new InvalidDataException("HTTPS URL required.");
   if(s.url.Length>8192||s.cookies==null||s.cookies.Length>512)throw new InvalidDataException("Invalid session size.");
   s.url=uri.AbsoluteUri;s.title=Field(s.title,2048,true);
   foreach(var c in s.cookies){
    if(c==null||!DomainMatches(uri.DnsSafeHost.ToLowerInvariant(),Field(c.domain,255,false)))throw new InvalidDataException("Cookie domain differs from the selected site.");
    Field(c.name,256,false);Field(c.value,16384,true);if(!Field(c.path,2048,false).StartsWith("/"))throw new InvalidDataException("Invalid cookie path.");
    if(c.expirationDate.HasValue&&(Double.IsNaN(c.expirationDate.Value)||Double.IsInfinity(c.expirationDate.Value)||c.expirationDate.Value<0||c.expirationDate.Value>253402300799))throw new InvalidDataException("Invalid expiry.");
   }
   s.ReceivedUtc=DateTime.UtcNow;return s;
  }
  public static string CookiesText(Session s){
   // Revalidate immediately before producing the per-operation cookie file.
   s=Parse(Json().Serialize(s));
   if(s.action!="session")throw new InvalidDataException("Session required.");
   var output=new StringBuilder("# Netscape HTTP Cookie File\n");
   foreach(var c in s.cookies){
    string domain=c.domain;if(c.httpOnly)domain="#HttpOnly_"+domain;
    output.Append(domain).Append('\t').Append(c.hostOnly?"FALSE":"TRUE").Append('\t').Append(c.path).Append('\t').Append(c.secure?"TRUE":"FALSE").Append('\t')
     .Append(c.expirationDate.HasValue?((long)c.expirationDate.Value).ToString(System.Globalization.CultureInfo.InvariantCulture):"0").Append('\t').Append(c.name).Append('\t').Append(c.value).Append('\n');
   }return output.ToString();
  }
  public static string Read(Stream stream){
   var prefix=new byte[4];ReadExactly(stream,prefix);int n=BitConverter.ToInt32(prefix,0);
   if(n<1||n>Limit)throw new InvalidDataException("Invalid message length.");
   var bytes=new byte[n];ReadExactly(stream,bytes);return new UTF8Encoding(false,true).GetString(bytes);
  }
  static void ReadExactly(Stream stream,byte[] buffer){int p=0;while(p<buffer.Length){int n=stream.Read(buffer,p,buffer.Length-p);if(n==0)throw new EndOfStreamException();p+=n;}}
  public static void Write(Stream stream,string text){var bytes=Encoding.UTF8.GetBytes(text);if(bytes.Length>Limit)throw new InvalidDataException();var prefix=BitConverter.GetBytes(bytes.Length);stream.Write(prefix,0,4);stream.Write(bytes,0,bytes.Length);stream.Flush();}
  public static string PipeName {get{using(var hash=SHA256.Create()){return "VideoDlyaNikogo."+BitConverter.ToString(hash.ComputeHash(Encoding.UTF8.GetBytes(WindowsIdentity.GetCurrent().User.Value))).Replace("-","").Substring(0,24);}}}
  public static bool NativeInvocation(string[] args){
   foreach(var arg in args)if(arg.StartsWith("chrome-extension://",StringComparison.Ordinal)||arg==FirefoxId)return true;
   return false;
  }
  public static bool AllowedCaller(string[] args){foreach(var arg in args)if(arg=="chrome-extension://"+ChromeId+"/"||arg==FirefoxId)return true;return false;}
  public static int RunNative(string[] args){
   string reply;string stage="identity";
   try{
    if(!AllowedCaller(args))throw new InvalidDataException();
    stage="message";var json=Read(Console.OpenStandardInput());Parse(json);
    using(var pipe=new NamedPipeClientStream(".",PipeName,PipeDirection.InOut,PipeOptions.Asynchronous)){
     stage="connect";pipe.Connect(2000);stage="transfer";Write(pipe,json);
     var pending=System.Threading.Tasks.Task.Factory.StartNew(()=>Read(pipe));
     if(!pending.Wait(5000))throw new IOException();reply=pending.Result;
    }
   }catch{reply=Json().Serialize(new{ok=false,message="Не удалось передать сеанс ("+stage+"). Запустите приложение и проверьте настройку связи; данные не сохранены."});}
   try{Write(Console.OpenStandardOutput(),reply);}catch{return 1;}return 0;
  }
 }
 public static class Inbox {
  static readonly object gate=new object();static Session pending;static volatile bool running;static NamedPipeServerStream active;
  public static DateTime LastContactUtc {get;private set;}
  public static string LastError {get;private set;}
  public static bool Start(){lock(gate){if(running)return true;running=true;}new Thread(Loop){IsBackground=true,Name="Browser session inbox"}.Start();return true;}
  static void Loop(){while(running){
   try{
    var acl=new PipeSecurity();acl.AddAccessRule(new PipeAccessRule(WindowsIdentity.GetCurrent().User,PipeAccessRights.FullControl,AccessControlType.Allow));
    using(var pipe=new NamedPipeServerStream(Protocol.PipeName,PipeDirection.InOut,1,PipeTransmissionMode.Byte,PipeOptions.Asynchronous,4096,4096,acl)){
     lock(gate){active=pipe;}pipe.WaitForConnection();
     var read=System.Threading.Tasks.Task.Factory.StartNew(()=>Protocol.Read(pipe));
     if(!read.Wait(5000))throw new IOException();var session=Protocol.Parse(read.Result);bool accepted;
     lock(gate){LastContactUtc=DateTime.UtcNow;accepted=session.action=="ping"||pending==null;if(session.action=="session"&&accepted)pending=session;}
     Protocol.Write(pipe,Protocol.Json().Serialize(new{ok=accepted,message=accepted?"Связь установлена; проверьте окно приложения.":"В приложении уже ожидает другой сеанс. Подтвердите или отклоните его."}));
    }
   }catch(Exception error){LastError=error.GetType().Name;if(running)Thread.Sleep(100);}finally{lock(gate){active=null;}}
  }}
  public static Session Take(){lock(gate){var value=pending;pending=null;return value;}}
  public static void Stop(){lock(gate){running=false;pending=null;if(active!=null)active.Dispose();}}
 }
 public static class Setup {
  public const string Version="0.2.0";
  static string Root {get{return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"VideoDlyaNikogo","BrowserIntegration",Version);}}
  public static string Key(string browser){switch(browser){case "chrome":case "opera":return @"Software\Google\Chrome\NativeMessagingHosts\"+Protocol.Host;case "edge":return @"Software\Microsoft\Edge\NativeMessagingHosts\"+Protocol.Host;case "firefox":return @"Software\Mozilla\NativeMessagingHosts\"+Protocol.Host;default:throw new ArgumentException("Unknown browser.");}}
  public static string Folder(string browser){Key(browser);return Path.Combine(Root,browser=="firefox"?"firefox":"chromium");}
  public static string ManifestPath(string browser){return Path.Combine(Root,browser=="firefox"?"native.firefox.json":"native.chromium.json");}
  public static string Page(string browser){switch(browser){case "chrome":return "chrome://extensions";case "opera":return "opera://extensions";case "edge":return "edge://extensions";case "firefox":return "about:debugging#/runtime/this-firefox";default:throw new ArgumentException();}}
  public static string BrowserExe(string browser){
   string[] candidates;
   string pf=Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),p86=Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86),local=Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
   switch(browser){
    case "chrome":candidates=new[]{Path.Combine(pf,@"Google\Chrome\Application\chrome.exe"),Path.Combine(p86,@"Google\Chrome\Application\chrome.exe"),Path.Combine(local,@"Google\Chrome\Application\chrome.exe")};break;
    case "edge":candidates=new[]{Path.Combine(p86,@"Microsoft\Edge\Application\msedge.exe"),Path.Combine(pf,@"Microsoft\Edge\Application\msedge.exe")};break;
    case "firefox":candidates=new[]{Path.Combine(pf,@"Mozilla Firefox\firefox.exe"),Path.Combine(p86,@"Mozilla Firefox\firefox.exe")};break;
    case "opera":candidates=new[]{Path.Combine(local,@"Programs\Opera GX\launcher.exe"),Path.Combine(local,@"Programs\Opera\launcher.exe"),Path.Combine(pf,@"Opera\launcher.exe")};break;
    default:throw new ArgumentException();
   }foreach(var path in candidates)if(File.Exists(path))return path;return null;
  }
  public static void OpenPage(string browser){var exe=BrowserExe(browser);if(exe==null)throw new IOException("Выбранный браузер не найден. Откройте его страницу расширений вручную.");System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(exe,Page(browser)){UseShellExecute=true});}
  static void OwnedWrite(string path,byte[] bytes){
   if(File.Exists(path)){using(var sha=SHA256.Create()){if(Convert.ToBase64String(sha.ComputeHash(File.ReadAllBytes(path)))!=Convert.ToBase64String(sha.ComputeHash(bytes)))throw new IOException("В служебной папке уже есть другой файл. Сохраните его и выберите восстановление настройки вручную.");}return;}
   using(var stream=new FileStream(path,FileMode.CreateNew,FileAccess.Write,FileShare.None)){stream.Write(bytes,0,bytes.Length);}
  }
  public static string Prepare(string browser,byte[] archive,string sourceExe,bool register){
   Key(browser);string folder=Folder(browser);Directory.CreateDirectory(folder);
   ExtractArchive(archive,Root);
   string helper=Path.Combine(Root,"Video-dlya-nikogo.exe");OwnedWrite(helper,File.ReadAllBytes(sourceExe));
   object native=browser=="firefox"?(object)new{name=Protocol.Host,description="Видео для никого",path=helper,type="stdio",allowed_extensions=new[]{Protocol.FirefoxId}}:new{name=Protocol.Host,description="Видео для никого",path=helper,type="stdio",allowed_origins=new[]{"chrome-extension://"+Protocol.ChromeId+"/"}};
   string manifest=ManifestPath(browser);OwnedWrite(manifest,new UTF8Encoding(false).GetBytes(Protocol.Json().Serialize(native)));
   if(register){using(var hive=RegistryKey.OpenBaseKey(RegistryHive.CurrentUser,RegistryView.Registry64))using(var key=hive.CreateSubKey(Key(browser))){var existing=key.GetValue("") as string;if(existing!=null&&!String.Equals(existing,manifest,StringComparison.OrdinalIgnoreCase)&&!existing.StartsWith(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"VideoDlyaNikogo","BrowserIntegration")+"\\",StringComparison.OrdinalIgnoreCase))throw new IOException("Найдена другая регистрация связи. Она оставлена без изменений.");key.SetValue("",manifest,RegistryValueKind.String);}}
   return folder;
  }
  public static void ExtractArchive(byte[] archive,string directory){
   using(var memory=new MemoryStream(archive))using(var zip=new ZipArchive(memory,ZipArchiveMode.Read)){
    string root=Path.GetFullPath(directory).TrimEnd('\\')+"\\";
    foreach(var entry in zip.Entries){if(entry.FullName.EndsWith("/"))continue;if(entry.FullName.Contains(":")||entry.FullName.Contains("\\"))throw new InvalidDataException("Invalid extension archive path.");string target=Path.GetFullPath(Path.Combine(directory,entry.FullName.Replace('/',Path.DirectorySeparatorChar)));if(!target.StartsWith(root,StringComparison.OrdinalIgnoreCase))throw new InvalidDataException("Invalid extension archive path.");Directory.CreateDirectory(Path.GetDirectoryName(target));using(var input=entry.Open())using(var output=new MemoryStream()){input.CopyTo(output);OwnedWrite(target,output.ToArray());}}
   }
  }
  public static string Status(string browser){using(var hive=RegistryKey.OpenBaseKey(RegistryHive.CurrentUser,RegistryView.Registry64))using(var key=hive.OpenSubKey(Key(browser))){return key!=null&&String.Equals(key.GetValue("") as string,ManifestPath(browser),StringComparison.OrdinalIgnoreCase)&&File.Exists(ManifestPath(browser))?"Модуль связи подготовлен; установка расширения подтверждается в браузере.":"Модуль связи для этого браузера ещё не подготовлен.";}}
  public static byte[] EmbeddedArchive(){
   var assembly=System.Reflection.Assembly.GetExecutingAssembly();
   using(var input=assembly.GetManifestResourceStream("extension"))using(var expected=assembly.GetManifestResourceStream("extension.sha256")){
    if(input==null||expected==null)throw new IOException("Используйте собранный Portable EXE для настройки расширения.");
    using(var buffer=new MemoryStream())using(var text=new StreamReader(expected))using(var sha=SHA256.Create()){
     input.CopyTo(buffer);var bytes=buffer.ToArray();
     if(!String.Equals(BitConverter.ToString(sha.ComputeHash(bytes)).Replace("-",""),text.ReadToEnd().Trim(),StringComparison.OrdinalIgnoreCase))throw new InvalidDataException("Extension resource checksum failed.");
     return bytes;
    }
   }
  }
  public static string PrepareEmbedded(string browser){return Prepare(browser,EmbeddedArchive(),System.Reflection.Assembly.GetExecutingAssembly().Location,true);}
 }
}
