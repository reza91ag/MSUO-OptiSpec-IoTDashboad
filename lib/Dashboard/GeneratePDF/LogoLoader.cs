using System.Linq.Expressions;

namespace OptiSpec
{
using System.Text.Json.Nodes;
using MSUO.Logic;
using Microsoft.AspNetCore.Identity;
using System;
using System.Security.Cryptography;
using System.Threading.Tasks;
using Google.Cloud.Firestore.V1;
using Google.Api.Gax.ResourceNames;
using MSUO.Tools.Diagnostics;
using System.Text;
using Microsoft.AspNetCore.Http;

public partial class GeneratePDF
{
    public partial class Processor
    {
        private static byte[]? TryLoadLogo()
        {
            List<string> candidates =
                new List<string>();

            string? configured =
                Environment.GetEnvironmentVariable(
                    "OptiSpec_LOGO_PATH"
                );

            if (!string.IsNullOrWhiteSpace(configured))
            {
                candidates.Add(configured);
            }

            candidates.Add(
                Path.Combine(
                    AppContext.BaseDirectory,
                    "Assets",
                    "OptiSpec-logo.png"
                )
            );

            candidates.Add(
                Path.Combine(
                    Directory.GetCurrentDirectory(),
                    "Assets",
                    "OptiSpec-logo.png"
                )
            );

            candidates.Add(
                Path.Combine(
                    Directory.GetCurrentDirectory(),
                    "OptiSpec-logo.png"
                )
            );
            candidates.Add(
                "/assets/LetterHead-OptiSpec.png"
            );

            foreach (string path in candidates)
            {
                try
                {
                    if (File.Exists(path))
                    {
                        return File.ReadAllBytes(path);
                    }
                }
                catch
                {
                    // Logo is optional.
                }
            }

            return null;
        }
    }
}
}
