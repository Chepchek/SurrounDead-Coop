// SDCoopSteamLink: the question at the door - may this player come in? -
// asked over the Steam link before the game opens the tunnel, so that a
// refusal (mod version, password, ban, ...) comes before the world loads.
//
// Messages (reliable, Magic + UTF-8 text, fields separated by tabs):
//   host -> client  hi                               this helper answers questions
//   client -> host  ask <version> <name> <password>  name and password as hex
//   host -> client  ok | wait | no <refusal>         refusal: sdc_admin's KICK fields, "7|0.12.6"
// The host's mod decides (door.txt -> "answer" command, sdc_steamlink.lua).
// Nothing is sent to an older helper: an older host never says hi (the
// client goes on after GreetMs), an older client drops the hi (its game has
// not opened the tunnel yet). The host's own check in the world stays: this
// one only says the same thing earlier.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;

namespace SDCoopSteamLink
{
    static class DoorWire
    {
        static readonly byte[] Magic = Encoding.ASCII.GetBytes("\x01SDCoopDoor1\n");
        const int MaxText = 2000;

        public static byte[] Pack(string text)
        {
            byte[] t = Encoding.UTF8.GetBytes(text);
            byte[] b = new byte[Magic.Length + t.Length];
            Buffer.BlockCopy(Magic, 0, b, 0, Magic.Length);
            Buffer.BlockCopy(t, 0, b, Magic.Length, t.Length);
            return b;
        }

        // The fields of a door message, or null for a game datagram.
        public static string[] Unpack(byte[] data, int len)
        {
            if (len <= Magic.Length || len > Magic.Length + MaxText) return null;
            for (int i = 0; i < Magic.Length; i++) if (data[i] != Magic[i]) return null;
            return Encoding.UTF8.GetString(data, Magic.Length, len - Magic.Length).Split('\t');
        }

        public static bool IsHex(string s, int max)
        {
            if (s == null || s.Length > max || s.Length % 2 != 0) return false;
            foreach (char c in s) if (!Uri.IsHexDigit(c)) return false;
            return true;
        }

        // One word of printable ASCII: it goes into a line of a file.
        public static string Word(string s, int max)
        {
            StringBuilder b = new StringBuilder();
            foreach (char c in s ?? "") if (c > ' ' && c < 127 && b.Length < max) b.Append(c);
            return b.ToString();
        }
    }

    class DoorHost
    {
        class Ask
        {
            public string Id, Line;
            public bool Answered;
        }

        readonly Func<uint, byte[], bool> send;
        readonly string idPrefix;
        readonly Dictionary<uint, Ask> asks = new Dictionary<uint, Ask>();
        int seq;
        public bool Dirty;      // FileText changed

        public DoorHost(Func<uint, byte[], bool> send, string idPrefix)
        {
            this.send = send;
            this.idPrefix = idPrefix;
        }

        public void Greet(uint conn) { send(conn, DoorWire.Pack("hi")); }

        // One question per connection.
        public bool OnMessage(uint conn, ulong sid, string[] f)
        {
            if (f[0] != "ask" || f.Length < 4 || asks.ContainsKey(conn)) return false;
            if (!DoorWire.IsHex(f[2], 512) || !DoorWire.IsHex(f[3], 1024)) return false;
            Ask a = new Ask();
            a.Id = idPrefix + "-" + (++seq).ToString(CultureInfo.InvariantCulture);
            a.Line = "ask=" + a.Id + "\t" + sid.ToString(CultureInfo.InvariantCulture) + "\t" + DoorWire.Word(f[1], 32)
                + "\t" + f[2] + "\t" + f[3] + "\n";
            asks[conn] = a;
            Dirty = true;
            return true;
        }

        // The mod's answer: ok | wait | no <refusal>.
        public bool Answer(string id, string verdict, string refusal)
        {
            foreach (KeyValuePair<uint, Ask> kv in asks)
            {
                if (kv.Value.Id != id || kv.Value.Answered) continue;
                if (verdict == "wait") return send(kv.Key, DoorWire.Pack("wait"));
                if (verdict != "ok" && verdict != "no") return false;
                kv.Value.Answered = true;
                Dirty = true;
                return send(kv.Key, DoorWire.Pack(verdict == "ok" ? "ok" : "no\t" + DoorWire.Word(refusal, 64)));
            }
            return false;
        }

        public bool Pending(uint conn)
        {
            Ask a;
            return asks.TryGetValue(conn, out a) && !a.Answered;
        }

        public void Gone(uint conn)
        {
            if (Pending(conn)) Dirty = true;
            asks.Remove(conn);
        }

        // door.txt: the questions without an answer ("" = none, no file).
        public string FileText()
        {
            StringBuilder b = new StringBuilder();
            foreach (Ask a in asks.Values) if (!a.Answered) b.Append(a.Line);
            return b.ToString();
        }
    }

    class DoorClient
    {
        public const int GreetMs = 2500, AnswerMs = 20000, WaitMs = 150000;
        public enum Is { Idle, Greet, Asked, Wait, Ok, No }

        readonly Func<uint, byte[], bool> send;
        string question;
        bool greeted;
        uint conn;
        long since;
        public Is State;
        public string Refusal = "";
        public string Why = "";     // for the log

        public DoorClient(Func<uint, byte[], bool> send) { this.send = send; }

        // A new join; question: null when the mod gave nothing to ask with.
        public void Start(string version, string nameHex, string pwHex)
        {
            question = version == null ? null : "ask\t" + DoorWire.Word(version, 32) + "\t"
                + (DoorWire.IsHex(nameHex, 512) ? nameHex : "") + "\t" + (DoorWire.IsHex(pwHex, 1024) ? pwHex : "");
            Reset();
        }

        // The same question for another connection.
        public void Reset()
        {
            greeted = false;
            conn = 0;
            State = Is.Idle;
            Refusal = Why = "";
        }

        public void Up(uint c, long now)
        {
            conn = c;
            since = now;
            if (question == null) Go("nothing to ask");
            else if (greeted) AskNow(now);
            else State = Is.Greet;
        }

        void Go(string why)
        {
            State = Is.Ok;
            Why = why;
        }

        void AskNow(long now)
        {
            since = now;
            State = Is.Asked;
            if (!send(conn, DoorWire.Pack(question))) Go("the question was not sent");
        }

        public void OnMessage(string[] f, long now)
        {
            if (f[0] == "hi")
            {
                if (greeted) return;
                greeted = true;     // may come before this end knows it is connected (Up)
                if (State == Is.Greet) AskNow(now);
            }
            else if (State != Is.Asked && State != Is.Wait) return;
            else if (f[0] == "ok") Go("the host says yes");
            else if (f[0] == "wait")
            {
                if (State != Is.Wait) since = now;
                State = Is.Wait;
            }
            else if (f[0] == "no")
            {
                Refusal = DoorWire.Word(f.Length > 1 ? f[1] : "", 64);
                State = Is.No;
            }
        }

        public void Tick(long now)
        {
            if (State == Is.Greet && now - since > GreetMs) Go("an older host: it checks in its world");
            else if (State == Is.Asked && now - since > AnswerMs) Go("no answer: the host checks in its world");
            else if (State == Is.Wait && now - since > WaitMs)
            {
                Refusal = "4";
                State = Is.No;
            }
        }
    }
}
