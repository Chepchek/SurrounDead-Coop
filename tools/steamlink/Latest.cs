// SDCoopSteamLink: the number of the mod's newest release on GitHub.
//
// Asked once per game start, when the mod wants it (its setting
// update_check). GitHub answers <repo>/releases/latest with a redirect to
// .../releases/tag/v<version>: only that address is read. Nothing is
// downloaded or installed, and nothing about the player is sent.
using System;
using System.Net;
using System.Text.RegularExpressions;
using System.Threading;

namespace SDCoopSteamLink
{
    class Latest
    {
        const string Url = "https://github.com/Chepchek/SurrounDead-Coop/releases/latest";
        int started;
        public volatile string Version = "";    // "" = not known (yet)
        public volatile string Result;          // one line for the log, once there

        public void Ask()
        {
            if (Interlocked.Exchange(ref started, 1) != 0) return;
            ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    ServicePointManager.SecurityProtocol |= (SecurityProtocolType)3072;   // TLS 1.2
                    HttpWebRequest r = (HttpWebRequest)WebRequest.Create(Url);
                    r.Method = "HEAD";
                    r.AllowAutoRedirect = false;
                    r.UserAgent = "SDCoop";
                    r.Timeout = 15000;
                    using (WebResponse a = r.GetResponse()) Version = Parse(a.Headers["Location"]);
                    Result = Version != "" ? "the newest release is " + Version : "no release number in GitHub's answer";
                }
                catch (Exception e)
                {
                    Result = "GitHub not reached: " + e.Message;
                }
            });
        }

        public static string Parse(string location)
        {
            Match m = Regex.Match(location ?? "", @"/releases/tag/v?(\d{1,4}\.\d{1,4}\.\d{1,4})$");
            return m.Success ? m.Groups[1].Value : "";
        }
    }
}
