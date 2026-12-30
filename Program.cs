using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Reflection;
using System.Security.Principal;
using System.Text;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;

[assembly: AssemblyTitle("Conmutador de Ethernet")]
[assembly: AssemblyDescription("Alterna Ethernet entre DHCP e Internet Connection Sharing")]
[assembly: AssemblyCompany("Open source contributors")]
[assembly: AssemblyProduct("Conmutador de Ethernet")]
[assembly: AssemblyVersion("2.2.2.0")]
[assembly: AssemblyFileVersion("2.2.2.0")]

namespace EthernetModeSwitcher
{
    internal static class Program
    {
        [STAThread]
        private static void Main()
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);

            WindowsPrincipal principal = new WindowsPrincipal(WindowsIdentity.GetCurrent());
            if (!principal.IsInRole(WindowsBuiltInRole.Administrator))
            {
                MessageBox.Show(
                    "Esta aplicación necesita permisos de administrador para cambiar la red.",
                    "Permisos requeridos",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Warning);
                return;
            }

            Application.Run(new MainForm());
        }
    }

    internal sealed class EngineResult
    {
        public int ExitCode;
        public string Output;
        public string Error;
    }

    internal sealed class NetworkState
    {
        public string Mode = "Unknown";
        public string Address = "—";
        public string Link = "—";
        public bool Success;
        public string FailureSummary = "";
    }

    internal sealed class MainForm : Form
    {
        private readonly Color Ink = Color.FromArgb(23, 34, 52);
        private readonly Color Muted = Color.FromArgb(96, 108, 126);
        private readonly Color Background = Color.FromArgb(244, 247, 251);
        private readonly Color Blue = Color.FromArgb(39, 110, 241);
        private readonly Color Green = Color.FromArgb(25, 151, 102);
        private readonly Color Orange = Color.FromArgb(211, 130, 30);
        private readonly Color Red = Color.FromArgb(190, 54, 54);

        private Label modeLabel;
        private Label topologyLabel;
        private Label detailLabel;
        private Button actionButton;
        private Button refreshButton;
        private Label resultLabel;
        private ProgressBar progress;
        private string currentMode = "Unknown";
        private string enginePath;

        public MainForm()
        {
            Text = "Conmutador de Ethernet";
            StartPosition = FormStartPosition.CenterScreen;
            ClientSize = new Size(640, 440);
            FormBorderStyle = FormBorderStyle.FixedSingle;
            MaximizeBox = false;
            BackColor = Background;
            Font = new Font("Segoe UI", 10f, FontStyle.Regular, GraphicsUnit.Point);
            Icon = SystemIcons.Shield;

            BuildUi();

            try
            {
                enginePath = ExtractEmbeddedEngine();
            }
            catch (Exception ex)
            {
                MessageBox.Show("No se pudo preparar el motor de red:\n\n" + ex.Message, "Error", MessageBoxButtons.OK, MessageBoxIcon.Error);
                actionButton.Enabled = false;
                refreshButton.Enabled = false;
            }

            Shown += async delegate { await RefreshStateAsync(); };
            FormClosed += delegate { DeleteEngineCopy(); };
        }

        private void BuildUi()
        {
            Panel header = new Panel();
            header.Dock = DockStyle.Top;
            header.Height = 86;
            header.BackColor = Ink;
            Controls.Add(header);

            Label title = new Label();
            title.Text = "Modo de Ethernet";
            title.ForeColor = Color.White;
            title.Font = new Font("Segoe UI Semibold", 20f, FontStyle.Bold);
            title.AutoSize = true;
            title.Location = new Point(24, 15);
            header.Controls.Add(title);

            Label subtitle = new Label();
            subtitle.Text = "Un botón cambia entre recibir y compartir Internet";
            subtitle.ForeColor = Color.FromArgb(190, 204, 224);
            subtitle.AutoSize = true;
            subtitle.Location = new Point(27, 54);
            header.Controls.Add(subtitle);

            Panel card = new Panel();
            card.BackColor = Color.White;
            card.BorderStyle = BorderStyle.FixedSingle;
            card.Location = new Point(24, 108);
            card.Size = new Size(592, 146);
            Controls.Add(card);

            Label currentCaption = new Label();
            currentCaption.Text = "ESTADO ACTUAL";
            currentCaption.ForeColor = Muted;
            currentCaption.Font = new Font("Segoe UI Semibold", 8.5f, FontStyle.Bold);
            currentCaption.AutoSize = true;
            currentCaption.Location = new Point(18, 14);
            card.Controls.Add(currentCaption);

            modeLabel = new Label();
            modeLabel.Text = "Comprobando…";
            modeLabel.ForeColor = Ink;
            modeLabel.Font = new Font("Segoe UI Semibold", 16f, FontStyle.Bold);
            modeLabel.AutoSize = true;
            modeLabel.Location = new Point(17, 36);
            card.Controls.Add(modeLabel);

            topologyLabel = new Label();
            topologyLabel.Text = "Leyendo la configuración de Windows";
            topologyLabel.ForeColor = Ink;
            topologyLabel.Font = new Font("Segoe UI", 11f, FontStyle.Regular);
            topologyLabel.AutoSize = true;
            topologyLabel.Location = new Point(19, 76);
            card.Controls.Add(topologyLabel);

            detailLabel = new Label();
            detailLabel.Text = "";
            detailLabel.ForeColor = Muted;
            detailLabel.AutoSize = true;
            detailLabel.Location = new Point(20, 108);
            card.Controls.Add(detailLabel);

            actionButton = new Button();
            actionButton.Text = "ESPERA…";
            actionButton.FlatStyle = FlatStyle.Flat;
            actionButton.FlatAppearance.BorderSize = 0;
            actionButton.BackColor = Blue;
            actionButton.ForeColor = Color.White;
            actionButton.Font = new Font("Segoe UI Semibold", 11f, FontStyle.Bold);
            actionButton.Cursor = Cursors.Hand;
            actionButton.Location = new Point(24, 274);
            actionButton.Size = new Size(592, 62);
            actionButton.Enabled = false;
            actionButton.Click += async delegate { await SwitchModeAsync(); };
            Controls.Add(actionButton);

            resultLabel = new Label();
            resultLabel.Text = "La red puede interrumpirse unos segundos durante el cambio.";
            resultLabel.ForeColor = Muted;
            resultLabel.TextAlign = ContentAlignment.MiddleLeft;
            resultLabel.Location = new Point(24, 350);
            resultLabel.Size = new Size(454, 42);
            Controls.Add(resultLabel);

            refreshButton = new Button();
            refreshButton.Text = "Actualizar";
            refreshButton.FlatStyle = FlatStyle.Flat;
            refreshButton.FlatAppearance.BorderColor = Color.FromArgb(205, 213, 224);
            refreshButton.BackColor = Color.White;
            refreshButton.ForeColor = Ink;
            refreshButton.Cursor = Cursors.Hand;
            refreshButton.Location = new Point(494, 355);
            refreshButton.Size = new Size(122, 34);
            refreshButton.Click += async delegate { await RefreshStateAsync(); };
            Controls.Add(refreshButton);

            progress = new ProgressBar();
            progress.Style = ProgressBarStyle.Marquee;
            progress.MarqueeAnimationSpeed = 24;
            progress.Location = new Point(24, 412);
            progress.Size = new Size(592, 5);
            progress.Visible = false;
            Controls.Add(progress);
        }

        private async Task RefreshStateAsync()
        {
            if (String.IsNullOrEmpty(enginePath)) return;
            SetBusy(true, "Comprobando la configuración…");
            EngineResult result = await Task.Run(delegate { return RunEngine("Status", false); });

            if (result.ExitCode != 0)
            {
                ShowUnknown("No se pudo leer la configuración", GetUsefulError(result));
                SetBusy(false, null);
                return;
            }

            try
            {
                NetworkState state = ParseState(result.Output);
                ApplyState(state);
                resultLabel.Text = "Estado actualizado.";
                resultLabel.ForeColor = Muted;
            }
            catch (Exception ex)
            {
                ShowUnknown("Respuesta no reconocida", ex.Message);
            }

            SetBusy(false, null);
        }

        private async Task SwitchModeAsync()
        {
            string requestedAction;
            string confirmation;

            if (currentMode == "Share")
            {
                requestedAction = "Receive";
                confirmation =
                    "Ethernet dejará de compartir Internet y recibirá IP y DNS automáticamente del router.\n\n¿Continuar?";
            }
            else if (currentMode == "Receive")
            {
                requestedAction = "Share";
                confirmation =
                    "Este equipo recibirá Internet por Wi‑Fi y lo compartirá por Ethernet.\n\n" +
                    "El access point debe estar en modo AP/bridge, con su DHCP desactivado.\n\n¿Continuar?";
            }
            else
            {
                requestedAction = "Receive";
                confirmation =
                    "La configuración actual no es uno de los dos modos conocidos.\n\n" +
                    "Se restablecerá Ethernet a IP y DNS automáticos. ¿Continuar?";
            }

            DialogResult answer = MessageBox.Show(
                confirmation,
                "Confirmar cambio de red",
                MessageBoxButtons.YesNo,
                requestedAction == "Share" ? MessageBoxIcon.Warning : MessageBoxIcon.Question);
            if (answer != DialogResult.Yes) return;

            SetBusy(true, requestedAction == "Share" ? "Activando Internet compartido…" : "Activando DHCP en Ethernet…");
            EngineResult change = await Task.Run(delegate { return RunEngine(requestedAction, true); });

            if (change.ExitCode != 0)
            {
                ShowOperationError(GetUsefulError(change));
                SetBusy(false, null);
                return;
            }

            EngineResult verification = await Task.Run(delegate { return RunEngine("Verify", false); });
            bool verified = false;
            string verificationDetail = "";
            if (verification.ExitCode == 0)
            {
                try
                {
                    NetworkState verificationState = ParseState(verification.Output);
                    verified = verificationState.Success && verificationState.Mode == requestedAction;
                    if (verificationState.Mode != requestedAction)
                        verificationDetail = "Windows detectó otro modo. " + verificationState.FailureSummary;
                    else verificationDetail = verificationState.FailureSummary;
                }
                catch (Exception ex)
                {
                    verificationDetail = ex.Message;
                }
            }
            else
            {
                verificationDetail = GetUsefulError(verification);
            }

            await RefreshStateAsync();
            if (verified)
            {
                resultLabel.Text = "Cambio terminado y verificado.";
                resultLabel.ForeColor = Green;
                MessageBox.Show("El cambio de red terminó y fue verificado.", "Listo", MessageBoxButtons.OK, MessageBoxIcon.Information);
            }
            else
            {
                resultLabel.Text = "El modo cambió, pero una comprobación requiere atención.";
                resultLabel.ForeColor = Orange;
                MessageBox.Show(
                    "El modo fue aplicado, pero la verificación no pasó por completo.\n\n" + verificationDetail,
                    "Revisar conexión",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Warning);
            }

            SetBusy(false, null);
        }

        private void ApplyState(NetworkState state)
        {
            currentMode = state.Mode;
            if (state.Mode == "Share")
            {
                modeLabel.Text = "COMPARTIENDO INTERNET";
                modeLabel.ForeColor = Green;
                topologyLabel.Text = "Wi‑Fi  →  Este equipo  →  Ethernet  →  Access point";
                detailLabel.Text = "Ethernet " + state.Address + "  ·  ICS activo  ·  " + state.Link;
                actionButton.Text = "CAMBIAR A: RECIBIR POR ETHERNET";
                actionButton.BackColor = Blue;
                actionButton.Enabled = true;
            }
            else if (state.Mode == "Receive")
            {
                modeLabel.Text = "RECIBIENDO POR ETHERNET";
                modeLabel.ForeColor = Blue;
                topologyLabel.Text = "Router / red  →  Ethernet  →  Este equipo";
                detailLabel.Text = "Ethernet " + state.Address + "  ·  DHCP automático  ·  " + state.Link;
                actionButton.Text = "CAMBIAR A: COMPARTIR WI‑FI";
                actionButton.BackColor = Green;
                actionButton.Enabled = true;
            }
            else
            {
                ShowUnknown("CONFIGURACIÓN NO RECONOCIDA", "Revisa adaptadores y roles ICS antes de cambiar.");
            }
        }

        private void ShowUnknown(string title, string detail)
        {
            currentMode = "Unknown";
            modeLabel.Text = title;
            modeLabel.ForeColor = Orange;
            topologyLabel.Text = "Windows no coincide con los dos modos soportados";
            detailLabel.Text = detail;
            actionButton.Text = "REVISA LOS ADAPTADORES";
            actionButton.BackColor = Blue;
            actionButton.Enabled = true;
        }

        private void ShowOperationError(string error)
        {
            resultLabel.Text = "No se aplicó el cambio.";
            resultLabel.ForeColor = Red;
            MessageBox.Show(error, "No se pudo cambiar la red", MessageBoxButtons.OK, MessageBoxIcon.Error);
        }

        private void SetBusy(bool busy, string message)
        {
            actionButton.Enabled = !busy && (currentMode == "Share" || currentMode == "Receive");
            refreshButton.Enabled = !busy;
            progress.Visible = busy;
            UseWaitCursor = busy;
            if (busy)
            {
                if (String.IsNullOrEmpty(message)) message = "Trabajando…";
                resultLabel.Text = message;
                resultLabel.ForeColor = Muted;
            }
        }

        private string ExtractEmbeddedEngine()
        {
            const string resourceName = "EthernetModeSwitcher.ethernet-mode.ps1";
            Assembly assembly = Assembly.GetExecutingAssembly();
            using (Stream stream = assembly.GetManifestResourceStream(resourceName))
            {
                if (stream == null) throw new InvalidOperationException("No se encontró el recurso " + resourceName + ".");
                using (StreamReader reader = new StreamReader(stream, Encoding.UTF8))
                {
                    string path = Path.Combine(Path.GetTempPath(), "ethernet-mode-" + Guid.NewGuid().ToString("N") + ".ps1");
                    File.WriteAllText(path, reader.ReadToEnd(), new UTF8Encoding(true));
                    return path;
                }
            }
        }

        private void DeleteEngineCopy()
        {
            if (String.IsNullOrEmpty(enginePath)) return;
            try
            {
                string fullPath = Path.GetFullPath(enginePath);
                string tempPath = Path.GetFullPath(Path.GetTempPath());
                if (fullPath.StartsWith(tempPath, StringComparison.OrdinalIgnoreCase) &&
                    Path.GetFileName(fullPath).StartsWith("ethernet-mode-", StringComparison.OrdinalIgnoreCase))
                {
                    File.Delete(fullPath);
                }
            }
            catch { }
        }

        private EngineResult RunEngine(string action, bool apply)
        {
            ProcessStartInfo info = new ProcessStartInfo();
            info.FileName = "powershell.exe";
            info.Arguments =
                "-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"" + enginePath +
                "\" -Action " + action +
                (apply ? " -Apply" : "");
            info.UseShellExecute = false;
            info.CreateNoWindow = true;
            info.RedirectStandardOutput = true;
            info.RedirectStandardError = true;
            info.StandardOutputEncoding = Encoding.UTF8;
            info.StandardErrorEncoding = Encoding.UTF8;

            using (Process process = Process.Start(info))
            {
                Task<string> outputTask = process.StandardOutput.ReadToEndAsync();
                Task<string> errorTask = process.StandardError.ReadToEndAsync();
                process.WaitForExit();
                Task.WaitAll(outputTask, errorTask);
                return new EngineResult
                {
                    ExitCode = process.ExitCode,
                    Output = outputTask.Result.Trim(),
                    Error = errorTask.Result.Trim()
                };
            }
        }

        private NetworkState ParseState(string json)
        {
            JavaScriptSerializer serializer = new JavaScriptSerializer();
            Dictionary<string, object> root = serializer.DeserializeObject(json) as Dictionary<string, object>;
            if (root == null) throw new InvalidOperationException("El motor no devolvió JSON válido.");
            Dictionary<string, object> state = GetDictionary(root, "State");
            Dictionary<string, object> target = GetDictionary(state, "Target");

            NetworkState parsed = new NetworkState();
            parsed.Mode = GetString(state, "Mode", "Unknown");
            parsed.Link = GetString(target, "Status", "—") + " · " + GetString(target, "LinkSpeed", "—");
            object[] addresses = GetArray(target, "Addresses");
            parsed.Address = addresses.Length > 0 ? Convert.ToString(addresses[0]) : "sin dirección";
            parsed.Success = GetBoolean(root, "Success", false);

            object checksValue;
            if (root.TryGetValue("Checks", out checksValue))
            {
                ArrayList failed = new ArrayList();
                object[] checks = checksValue as object[];
                if (checks != null)
                {
                    foreach (object checkValue in checks)
                    {
                        Dictionary<string, object> check = checkValue as Dictionary<string, object>;
                        if (check != null && !GetBoolean(check, "Passed", false))
                        {
                            failed.Add(GetString(check, "Name", "Comprobación") + ": " + GetString(check, "Detail", "sin detalle"));
                        }
                    }
                }
                parsed.FailureSummary = String.Join(Environment.NewLine, (string[])failed.ToArray(typeof(string)));
            }

            return parsed;
        }

        private static Dictionary<string, object> GetDictionary(Dictionary<string, object> parent, string key)
        {
            object value;
            Dictionary<string, object> dictionary;
            if (!parent.TryGetValue(key, out value) || (dictionary = value as Dictionary<string, object>) == null)
                throw new InvalidOperationException("Falta el bloque " + key + " en la respuesta.");
            return dictionary;
        }

        private static object[] GetArray(Dictionary<string, object> parent, string key)
        {
            object value;
            if (!parent.TryGetValue(key, out value) || value == null) return new object[0];
            object[] array = value as object[];
            return array ?? new object[] { value };
        }

        private static string GetString(Dictionary<string, object> parent, string key, string fallback)
        {
            object value;
            if (!parent.TryGetValue(key, out value) || value == null) return fallback;
            string text = Convert.ToString(value);
            return String.IsNullOrWhiteSpace(text) ? fallback : text;
        }

        private static bool GetBoolean(Dictionary<string, object> parent, string key, bool fallback)
        {
            object value;
            if (!parent.TryGetValue(key, out value) || value == null) return fallback;
            try { return Convert.ToBoolean(value); }
            catch { return fallback; }
        }

        private static string GetUsefulError(EngineResult result)
        {
            string text = !String.IsNullOrWhiteSpace(result.Error) ? result.Error : result.Output;
            if (String.IsNullOrWhiteSpace(text)) return "PowerShell terminó con código " + result.ExitCode + ".";
            string[] lines = text.Split(new[] { "\r\n", "\n" }, StringSplitOptions.RemoveEmptyEntries);
            for (int i = lines.Length - 1; i >= 0; i--)
            {
                if (lines[i].IndexOf("CategoryInfo", StringComparison.OrdinalIgnoreCase) < 0 &&
                    lines[i].IndexOf("FullyQualifiedErrorId", StringComparison.OrdinalIgnoreCase) < 0)
                    return lines[i].Trim();
            }
            return lines[0].Trim();
        }
    }
}
