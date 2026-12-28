// The plugin for OpenDeck and HubDeck: buttons that start and end the sharing in the SATR app and show how it goes.
// They start it with the address of a WebSocket, where both talk as in the SDK of Stream Deck.
// With the app it talks through its window, see ../runner/flutter_window.cpp.
// Compiled by build.ps1 with the compiler that comes with Windows, which knows C# 5.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net.WebSockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using Microsoft.Win32;

/// What the window of the app says about itself.
struct AppState {
    // As ComputerState in ../../lib/device.dart, or -1 when the app does not run.
    public int State, Online, Live;
}

static class App {
    const int Show = 1, Screen = 2, Camera = 3;

    delegate bool WindowVisitor(IntPtr window, IntPtr data);
    [DllImport("user32.dll")] static extern bool EnumWindows(WindowVisitor visitor, IntPtr data);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr GetProp(IntPtr window, string name);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern uint RegisterWindowMessage(string name);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr window, uint message, IntPtr first, IntPtr second);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
    [DllImport("user32.dll")] static extern bool AllowSetForegroundWindow(uint process);

    static readonly uint Command = RegisterWindowMessage("pl.wnryba.satr.command");

    static IntPtr Find() {
        var found = IntPtr.Zero;
        EnumWindows((window, data) => {
            if (GetProp(window, "pl.wnryba.satr.state") == IntPtr.Zero) return true;
            found = window;
            return false;
        }, IntPtr.Zero);
        return found;
    }

    // The numbers are one more than they mean, because 0 is no property.
    static int Read(IntPtr window, string name) {
        return Math.Max(0, GetProp(window, "pl.wnryba.satr." + name).ToInt32() - 1);
    }

    public static AppState Look() {
        var window = Find();
        if (window == IntPtr.Zero) return new AppState { State = -1 };
        return new AppState { State = Read(window, "state"), Online = Read(window, "online"), Live = Read(window, "live") };
    }

    /// Returns false when there is no app to do it.
    public static bool Press(string action) {
        var command = action == "screen" ? Screen : action == "camera" ? Camera : Show;
        var window = Find();
        if (window != IntPtr.Zero) {
            // The app may come to the front only when the program in front lets it.
            uint process;
            GetWindowThreadProcessId(window, out process);
            AllowSetForegroundWindow(process);
            return PostMessage(window, Command, new IntPtr(command), IntPtr.Zero);
        }
        var file = Installed();
        if (file == null) return false;
        Process.Start(new ProcessStartInfo(file, command == Screen ? "--share --hidden" : command == Camera ? "--share-camera --hidden" : "") { UseShellExecute = false });
        return true;
    }

    static string Installed() {
        // Written by the installer, see AppId in ../installer.iss.
        var folder = Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Uninstall\{6E1B5C52-6E0F-4B53-9C6B-6C8C0B6E5A41}_is1", "InstallLocation", null) as string;
        if (string.IsNullOrEmpty(folder)) folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), @"Programs\SATR");
        var file = Path.Combine(folder, "satr.exe");
        return File.Exists(file) ? file : null;
    }
}

static class Plugin {
    const string Prefix = "pl.wnryba.satr.";
    static readonly JavaScriptSerializer Json = new JavaScriptSerializer();
    static readonly ClientWebSocket Socket = new ClientWebSocket();
    // The buttons on the devices now, with the picture each of them has. Also the lock for the socket.
    static readonly Dictionary<string, string> Actions = new Dictionary<string, string>();
    static readonly Dictionary<string, string> Shown = new Dictionary<string, string>();

    static int Main(string[] arguments) {
        if (arguments.Length == 2 && arguments[0] == "--icons") {
            Pictures.SaveIcons(arguments[1]);
            return 0;
        }
        var options = new Dictionary<string, string>();
        for (var i = 0; i + 1 < arguments.Length; i += 2) options[arguments[i]] = arguments[i + 1];
        if (!options.ContainsKey("-port") || !options.ContainsKey("-pluginUUID") || !options.ContainsKey("-registerEvent")) return 1;

        Socket.ConnectAsync(new Uri("ws://127.0.0.1:" + options["-port"]), CancellationToken.None).Wait();
        Send(new Dictionary<string, object> { { "event", options["-registerEvent"] }, { "uuid", options["-pluginUUID"] } });
        using (new Timer(_ => Update(), null, 300, 300)) {
            // The program closes the connection when it ends, or just disappears.
            try { Listen(); } catch (AggregateException) { }
        }
        return 0;
    }

    static void Listen() {
        var buffer = new byte[16384];
        var message = new MemoryStream();
        while (Socket.State == WebSocketState.Open) {
            var part = Socket.ReceiveAsync(new ArraySegment<byte>(buffer), CancellationToken.None).Result;
            if (part.MessageType == WebSocketMessageType.Close) return;
            message.Write(buffer, 0, part.Count);
            if (!part.EndOfMessage) continue;
            var json = Json.DeserializeObject(Encoding.UTF8.GetString(message.ToArray())) as Dictionary<string, object>;
            message.SetLength(0);
            if (json != null) Handle(Text(json, "event"), Text(json, "context"), Text(json, "action"));
        }
    }

    static string Text(Dictionary<string, object> json, string name) {
        object value;
        return json.TryGetValue(name, out value) ? value as string ?? "" : "";
    }

    static void Handle(string name, string context, string action) {
        if (!action.StartsWith(Prefix)) return;
        action = action.Substring(Prefix.Length);
        lock (Actions) {
            if (name == "willDisappear") Actions.Remove(context);
            if (name == "willAppear") Actions[context] = action;
            // The program may draw the button again from the start.
            if (name == "willAppear" || name == "willDisappear") Shown.Remove(context);
        }
        if (name == "keyDown") {
            var done = false;
            try { done = App.Press(action); } catch (Exception) { }
            if (!done) lock (Actions) Send(new Dictionary<string, object> { { "event", "showAlert" }, { "context", context } });
        }
        Update();
    }

    /// Draws the buttons that should look different now.
    static void Update() {
        var app = App.Look();
        lock (Actions) {
            foreach (var button in Actions) {
                var look = button.Value + (button.Value == "online" ? " " + app.State + " " + app.Online + " " + app.Live : " " + app.State);
                string before;
                if (Shown.TryGetValue(button.Key, out before) && before == look) continue;
                Shown[button.Key] = look;
                Send(new Dictionary<string, object> {
                    { "event", "setImage" }, { "context", button.Key },
                    { "payload", new Dictionary<string, object> { { "image", Pictures.Button(button.Value, app) }, { "target", 0 } } },
                });
            }
        }
    }

    // Two messages at once would break the connection, so this is called with the lock, or before anything else runs.
    static void Send(Dictionary<string, object> message) {
        if (Socket.State != WebSocketState.Open) return;
        var bytes = Encoding.UTF8.GetBytes(Json.Serialize(message));
        try { Socket.SendAsync(new ArraySegment<byte>(bytes), WebSocketMessageType.Text, true, CancellationToken.None).Wait(); } catch (AggregateException) { }
    }
}
