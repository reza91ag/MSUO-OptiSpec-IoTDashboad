using System.Linq.Expressions;

namespace OptiSpec
{
using System.Text.Json.Nodes;
using MSUO.Logic;
using Microsoft.AspNetCore.Identity;
using System;
using System.Security.Cryptography;
using System.Threading.Tasks;
using Resend;
using Google.Cloud.Firestore.V1;
using Google.Api.Gax.ResourceNames;
using MSUO.Tools.Diagnostics;
using System.Text;
using Microsoft.AspNetCore.Http;

public class ResetPassword : LogicNode
{
    public class Processor
    {
        private Data resetPasswordDataRaw;
        private LogicNode parent;

        public Processor(Data data, LogicNode parent)
        {
            this.resetPasswordDataRaw = data;
            this.parent = parent;
        }

        private string generateToken()
        {
            resetPasswordDataRaw.watchDog?.Capture(
                "OptiSpec/ResetPassword: Generating cryptographically secure reset token."
            );

            byte[] randomBytes = new byte[32];

            using (var rng = RandomNumberGenerator.Create())
            {
                rng.GetBytes(randomBytes);
            }

            string token = Convert.ToBase64String(randomBytes)
                .TrimEnd('=')
                .Replace('+', '-')
                .Replace('/', '_');

            resetPasswordDataRaw.watchDog?.Capture(
                "OptiSpec/ResetPassword: Reset token generated successfully."
            );

            return token;
        }

        private async Task sendResetMail(string email, string token)
        {
            resetPasswordDataRaw.watchDog?.Capture(
                "OptiSpec/ResetPassword: Resolving Resend API configuration."
            );

            string apiKey =
                MSUO.Tools.SysConfig.LoadConfig()
                    .GetProperty("App")
                    .GetProperty("Mail-Service")
                    .GetProperty("Token")
                    .GetString()
                ?? string.Empty;

            if (string.IsNullOrWhiteSpace(apiKey))
            {
                resetPasswordDataRaw.watchDog?.Capture(
                    "OptiSpec/ResetPassword: Reset E-Mail aborted; Mail-Service Token is not configured in config.json."
                );

                throw new InvalidOperationException(
                    "Mail-Service Token is not configured in config.json."
                );
            }

            IResend resend = ResendClient.Create(apiKey);

            string resetLink =
                $"https://OptiSpec.msuo-runtime.io/forgot-password?token={Uri.EscapeDataString(token)}&mail={Uri.EscapeDataString(email)}";

            resetPasswordDataRaw.watchDog?.Capture(
                $"OptiSpec/ResetPassword: Sending reset E-Mail to {email}."
            );

            try
            {
                await resend.EmailSendAsync(
                    new EmailMessage()
                    {
                        From = "noreply@OptiSpec.msuo-runtime.io",
                        To = email,
                        Subject = "OptiSpec Password Reset",

                        HtmlBody = $"""
                            <p>Hello,</p>

                            <p>
                                A password reset was requested for your
                                OptiSpec Group.
                            </p>

                            <p>
                                <a href="{resetLink}">
                                    Reset your password
                                </a>
                            </p>

                            <p>
                                If you did not request this password reset,
                                you can ignore this email.
                            </p>

                            <p>OptiSpec</p>
                            """
                    }
                );
            }
            catch (Exception ex)
            {
                resetPasswordDataRaw.watchDog?.Capture(
                    $"OptiSpec/ResetPassword: Reset E-Mail delivery failed: {ex.Message}"
                );

                throw;
            }

            resetPasswordDataRaw.watchDog?.Capture(
                $"OptiSpec/ResetPassword: Reset E-Mail sent successfully to {email}."
            );
        }

        public async Task<Data> process()
        {
            resetPasswordDataRaw.watchDog?.Capture(
                "OptiSpec/ResetPassword: Resolving ResetPassword data."
            );

            Data processData =
                resetPasswordDataRaw.GetLeaf("ForgotPassword");

            if (!processData.value.ContainsKey("E-Mail") ||
                processData.value["E-Mail"] == null)
            {
                resetPasswordDataRaw.watchDog?.Capture(
                    "OptiSpec/ResetPassword: ResetPassword request contains no E-Mail."
                );

                return Data.Ack("Failure", "E-Mail is required.");
            }

            string email = processData.value["E-Mail"].ToString();

            if (string.IsNullOrWhiteSpace(email))
            {
                resetPasswordDataRaw.watchDog?.Capture(
                    "OptiSpec/ResetPassword: ResetPassword request contains an empty E-Mail."
                );

                return Data.Ack("Failure", "E-Mail is required.");
            }

            Data readData = new Data(email, "User");
            readData.watchDog = resetPasswordDataRaw.watchDog;

            resetPasswordDataRaw.watchDog?.Capture(
                "OptiSpec/ResetPassword: Routing user lookup to ReadFromDB."
            );

            readData = await parent.Route(readData, "ReadFromDB");

            if (readData == null)
            {
                resetPasswordDataRaw.watchDog?.Capture(
                    "OptiSpec/ResetPassword: User lookup returned no user."
                );

                return Data.Ack("Failure", "User does not exist.");
            }

            readData.watchDog = resetPasswordDataRaw.watchDog;

            Data userData = readData.GetLeaf(email);

            if (userData == null)
            {
                resetPasswordDataRaw.watchDog?.Capture(
                    "OptiSpec/ResetPassword: User DUP could not be resolved from ReadFromDB response."
                );

                return Data.Ack("Failure", "User does not exist.");
            }

            if (userData.value == null)
            {
                resetPasswordDataRaw.watchDog?.Capture(
                    "OptiSpec/ResetPassword: Resolved user contains no value object."
                );

                return Data.Ack("Failure", "Stored user data is invalid.");
            }

            if (processData.value.ContainsKey("Token"))
            {
                resetPasswordDataRaw.watchDog?.Capture(
                    "OptiSpec/ResetPassword: Reset-token flow selected."
                );

                if (processData.value["Token"] == null)
                    return Data.Ack("Failure", "Invalid reset token.");

                string claimedToken = processData.value["Token"].ToString();

                if (string.IsNullOrWhiteSpace(claimedToken))
                    return Data.Ack("Failure", "Invalid reset token.");

                if (!userData.value.ContainsKey("ResetToken") ||
                    userData.value["ResetToken"] == null)
                {
                    return Data.Ack("Failure", "Invalid reset token.");
                }

                string storedToken = userData.value["ResetToken"].ToString();

                if (!claimedToken.Equals(storedToken))
                    return Data.Ack("Failure", "Invalid reset token.");

                if (!processData.value.ContainsKey("Password") ||
                    processData.value["Password"] == null)
                {
                    return Data.Ack("Failure", "Password is required.");
                }

                string password = processData.value["Password"].ToString();

                if (string.IsNullOrWhiteSpace(password))
                    return Data.Ack("Failure", "Password is required.");

                var hasher = new PasswordHasher<string>();

                userData.value["HashedPassword"] =
                    hasher.HashPassword(email, password);

                userData.value.Remove("ResetToken");

                Data persistedData =
                    await parent.Route(readData, "PersistToDB");

                if (persistedData == null)
                    return Data.Ack("Failure", "Password could not be updated.");

                return Data.Ack("Success", "Password reset successfully!");
            }

            resetPasswordDataRaw.watchDog?.Capture(
                "OptiSpec/ResetPassword: Reset-request flow selected."
            );

            string token = generateToken();

            userData.value["ResetToken"] = token;

            resetPasswordDataRaw.watchDog?.Capture(
                "OptiSpec/ResetPassword: Routing reset token to PersistToDB."
            );

            Data tokenPersistedData =
                await parent.Route(readData, "PersistToDB");

            if (tokenPersistedData == null)
            {
                return Data.Ack(
                    "Failure",
                    "Password reset could not be initiated."
                );
            }

            resetPasswordDataRaw.watchDog?.Capture(
                "OptiSpec/ResetPassword: Reset token persisted successfully."
            );

            await sendResetMail(email, token);

            resetPasswordDataRaw.watchDog?.Capture(
                "OptiSpec/ResetPassword: Password-reset request completed successfully."
            );

            return Data.Ack(
                "Success",
                $"Reset E-Mail sent to {email}. Please follow the instructions sent to your inbox."
            );
        }
    }

    private Processor processor;

    public ResetPassword()
    {
        this.id = "ResetPassword";
    }

    public override async Task<Data> Execute(Data data)
    {
        try
        {
            base._sign(data);

            this.processor = new Processor(data, this);

            return await this.processor.process();
        }
        catch (Exception ex)
        {
            data.watchDog?.Capture(
                $"OptiSpec/ResetPassword: Unhandled failure: {ex.Message}"
            );

            data.watchDog?.fail();
            Console.WriteLine(ex.Message);

            return null;
        }
    }
}
}
