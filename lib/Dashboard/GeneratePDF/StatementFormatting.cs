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
        private static bool TryParseDecimal(
            string? value,
            out decimal number)
        {
            number = 0m;

            if (string.IsNullOrWhiteSpace(value))
                return false;

            string normalized =
                value
                    .Trim()
                    .Replace(',', '.');

            return decimal.TryParse(
                normalized,
                System.Globalization.NumberStyles.Float,
                System.Globalization.CultureInfo.InvariantCulture,
                out number
            );
        }

        private static string FormatNumber(
            string? value)
        {
            if (string.IsNullOrWhiteSpace(value))
                return "0.00";

            if (!TryParseDecimal(
                    value,
                    out decimal number))
            {
                return "0.00";
            }

            decimal rounded = Math.Round(
                number,
                2,
                MidpointRounding.AwayFromZero
            );

            return rounded.ToString(
                "F2",
                System.Globalization.CultureInfo.InvariantCulture
            );
        }

        private static string GetText(
            Data data,
            string key)
        {
            if (data?.value == null)
                return "";

            if (!data.value.TryGetPropertyValue(
                    key,
                    out JsonNode? node))
            {
                return "";
            }

            return node?.ToString() ?? "";
        }

        private static string FirstNonEmpty(
            params string[] values)
        {
            foreach (string value in values)
            {
                if (!string.IsNullOrWhiteSpace(value))
                    return value;
            }

            return "";
        }
    }
}
}
