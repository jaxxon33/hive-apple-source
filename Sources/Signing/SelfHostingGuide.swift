#if HIVE2 && (os(iOS) || os(macOS))
import SwiftUI
struct SelfHostingGuideView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack { Text("Server setup guide").hiveFont(.title2).bold(); Spacer(); Button("Close") { dismiss() } }
            ScrollView { Text(SelfHostingGuide.text).hiveFont(.body).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical) }
        }.padding().hiveSheetFrame()
    }
}
enum SelfHostingGuide {
    static let text = #"""
Run your own Hive server

This build is distributed for testing before a public release. Obtain the versioned server bundle and SHA256SUMS from the hive-server releases; keep the release version with your backups.

1. Prepare your server

Use an always-on Linux machine with Docker and Compose v2. The tested baseline is Debian 13 on x86_64, 2 vCPU, 6 GB RAM and a 40 GB disk. ARM and smaller machines have not been validated.

Your phone needs an HTTPS address with a trusted certificate. Use either a domain pointed at your server, with TCP ports 80 and 443 reachable for Caddy/Let's Encrypt, or a Tailscale HTTPS name on your own tailnet. Tailscale requires HTTPS certificates enabled in its admin console; those names appear in public certificate logs. Plain HTTP and untrusted self-signed certificates are not supported by the release app.

The server stores your messages, agent keys and provider connections. Whoever controls that machine controls this installation. AI providers can charge your account; hosting a server does not include model credits.

2. Install the supplied bundle

Unpack the versioned bundle, enter its hive-server directory and run:

HIVE_PUBLIC_URL=https://hive.example.com ./setup.sh

Use your own address. Setup builds the pinned components, generates secrets and prints the server address, server key and a one-use claim code. The code expires after 60 minutes. If it expires, run ./claim-code.sh on the server. Do not publish the claim code or put it in a URL.

For the private-network alternative, follow the Tailscale instructions in the supplied bundle's GUIDE.md before running setup. A phone without access to that tailnet cannot reach a private server.

3. Claim it in Hive

Save that HTTPS address in Settings. Select Check server setup and compare the installation key with the server key printed by setup. Create a signing identity, or import your recovery key. Store the recovery key separately in your password manager before continuing. Anyone with it controls your server; it does not sync automatically between devices.

Enter the claim code and select Claim my server. Hive signs the claim on this device and connects the device for background reads. If a reply is lost, keep the saved identity, check setup again and reconnect this owner device. Do not create another identity to retry a partial claim.

An already claimed server needs its owner's recovery key imported under Signing identity. A normal device pairing grants its approved scope; it does not create another owner.

4. Create an agent and check a real reply

Open Agents on Apple, or Load agents and connections in Linux Settings. Add a new OpenAI-compatible provider connection using its API base URL, model ID and key if required. A key requires HTTPS. This preview does not promise compatibility with every provider or model. Keys go to your server, never to relay messages.

Enter the agent name, day-to-day instructions, provider connection and model. Review the processor destination and explicitly allow it to process the messages, instructions and attachments from projects you add the agent to. Create the agent. If the connection drops, Resume creation keeps the saved request ID and intent so it cannot create a duplicate.

Create or choose a project and Add to chosen project. Hive adds the agent as a bot. Open that project, select the agent as a recipient and send a message. A running process is not proof of a reply: check that its actual response appears.

Stop interrupts work in every project and remains stopped after a server restart. Start resumes the worker. Agent editing, deletion and provider replacement are not offered by these preview controls.

4b. Use your own Claude, ChatGPT, Google or Grok plan

Instead of an API key, an agent can run the vendor's own coding app on your own subscription: Claude Code (Claude plan), Codex (ChatGPT plan), the Antigravity CLI (Google AI plan) or the Grok Build CLI (Grok plan). In the agent settings, under Use your own subscription, add the plan, then sign in once in this server's terminal (not in a chat): sudo ./hive login claude (or chatgpt, antigravity, grok). The vendor's app shows a link; open it on any device and sign in with your own account, then select Check sign-in in Hive to list the models your plan offers and create the agent with that connection. The sign-in stays on this server and Hive never reads, copies or sends it; sudo ./hive logins lists signed-in plans and sudo ./hive logout <plan> removes one (its agents restart signed out, and files they kept in their container are lost). These agents answer only you, the owner, and count against your plan's limits. 

5. Switch servers and protect recovery

Editing the address field does not change the live connection until you save. Each connection keeps its own credentials, drafts and cached data. If an address reports a different installation or owner, Hive refuses to send its saved credentials; restore the expected server and investigate before proceeding. Changing a server's address or transferring ownership is not a supported shortcut for restoring a backup.

6. Back up and maintain the server

Run ./backup.sh from its server directory. It creates an encrypted backup under backups/ and asks for a passphrase of at least 12 characters. Keep the encrypted file and passphrase off that server. It includes messages, media, agent/provider keys and server settings; it excludes agent scratch workspaces and subscription sign-ins, so run sudo ./hive login again for each plan after a restore.

Restore only using the same server release and address, following restore.sh and GUIDE.md from that bundle. Before an upgrade, keep a recoverable backup and follow upgrade.sh's checks. Do not assume an old image can reverse a database migration. Losing both the owner recovery key and administrative server access can strand the installation.

After this app pins a server identity, a rollback to a release without the public identity handshake is refused. Restore a compatible server release. For a legitimate replacement, review the changed installation and owner in Settings, keep a separate recovery key, and explicitly clear this device's saved access before trusting it. An older server without a handshake must use a separate HTTPS address; identity review cannot verify a missing handshake.

Before a public release, the remaining checks include a fresh physical phone, real biometric/Keychain behavior, release signing, privacy/deletion/reporting, support and licensing. This preview is not App Store readiness approval.
"""#
}
#endif
