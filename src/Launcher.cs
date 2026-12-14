using System;
using System.IO;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Windows.Forms;
using System.Management.Automation;
using System.Management.Automation.Runspaces;
using System.Threading;

internal static class Launcher {
    static byte[] Resource(string name) {
        using (var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream(name)) {
            if (stream == null) return null;
            using (var buffer = new MemoryStream()) { stream.CopyTo(buffer); return buffer.ToArray(); }
        }
    }
    static byte[] VerifiedResource(string name) {
        var bytes = Resource(name);
        var expected = Resource(name + ".sha256");
        if (bytes == null || expected == null) throw new InvalidDataException("Missing embedded resource: " + name);
        using (var sha = SHA256.Create()) {
            var actual = BitConverter.ToString(sha.ComputeHash(bytes)).Replace("-", "");
            if (!String.Equals(actual, Encoding.ASCII.GetString(expected).Trim(), StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Embedded resource checksum failed: " + name);
        }
        return bytes;
    }
    [STAThread]
    static int Main(string[] args) {
        string directory = null;
        bool check = args.Length == 1 && args[0] == "--self-check";
        try {
            if(VideoBridge.Protocol.NativeInvocation(args)) return VideoBridge.Protocol.RunNative(args);
            if(args.Length==2 && args[0]=="--prepare-extension") { VideoBridge.Setup.PrepareEmbedded(args[1]); return 0; }
            VideoBridge.Setup.EmbeddedArchive();
            var script = VerifiedResource("payload");
            if (script.Length < 1000 || script[0] != 0xef || script[1] != 0xbb || script[2] != 0xbf)
                throw new InvalidDataException("Invalid PowerShell UTF-8 payload.");
            var music = Resource("music") == null ? null : VerifiedResource("music");
            if (check) return 0;
            directory = Path.Combine(Path.GetTempPath(), "LogSeer-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(directory);
            var scriptPath = Path.Combine(directory, "Application.ps1");
            File.WriteAllBytes(scriptPath, script);
            var home = AppDomain.CurrentDomain.BaseDirectory;
#if GAMMA
            Environment.SetEnvironmentVariable("LOGSEER_GAMMA_PORTABLE_HOME", home);
            Environment.SetEnvironmentVariable("LOGSEER_GAMMA_EMBEDDED_MUSIC", null);
            if (music != null) {
                var musicPath = Path.Combine(directory, "menu.mp3");
                File.WriteAllBytes(musicPath, music);
                Environment.SetEnvironmentVariable("LOGSEER_GAMMA_EMBEDDED_MUSIC", musicPath);
            }
#else
            Environment.SetEnvironmentVariable("VIDEO_PORTABLE_HOME", home);
#endif
            var state = InitialSessionState.CreateDefault();
            state.ExecutionPolicy = Microsoft.PowerShell.ExecutionPolicy.Bypass;
            using (var runspace = RunspaceFactory.CreateRunspace(state)) {
                runspace.ApartmentState = ApartmentState.STA;
                runspace.ThreadOptions = PSThreadOptions.UseCurrentThread;
                runspace.Open();
                using (var shell = PowerShell.Create()) {
                    shell.Runspace = runspace;
                    shell.AddCommand(scriptPath);
                    for (int i = 0; i < args.Length; i++) {
                        if (args[i].StartsWith("-")) {
                            var key = args[i].TrimStart('-');
                            if (i + 1 < args.Length && !args[i + 1].StartsWith("-")) shell.AddParameter(key, args[++i]);
                            else shell.AddParameter(key);
                        } else shell.AddArgument(args[i]);
                    }
                    shell.Invoke();
                    // Handled discovery errors (e.g. absent optional tools) also
                    // populate Streams.Error. Invoke throws for unhandled failures.
                    var exitCode = runspace.SessionStateProxy.GetVariable("LASTEXITCODE");
                    if (exitCode is int) return (int)exitCode;
                }
            }
            return 0;
        } catch (Exception error) {
            if (!check) MessageBox.Show(error.Message, "LogSeer", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        } finally {
            VideoBridge.Inbox.Stop();
            if (directory != null) {
                try { File.Delete(Path.Combine(directory, "menu.mp3")); File.Delete(Path.Combine(directory, "Application.ps1")); Directory.Delete(directory); }
                catch (IOException) { } catch (UnauthorizedAccessException) { }
            }
        }
    }
}
