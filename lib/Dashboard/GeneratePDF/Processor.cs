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
        private readonly Data dataRaw;

        private readonly LogicNode parent;

        public Processor(Data data, LogicNode parent)
        {
            this.dataRaw = data;
            this.parent = parent;
        }

        public async Task<Data> process()
        {
            dataRaw.watchDog?.Capture(
                "OptiSpec/GeneratePDF: Validating statement request."
            );

            /*
             * Validate mutates/returns the node containing AuthToken in the
             * current OptiSpec implementation. Validate a clone so the
             * original statement filter remains intact.
             */
            Data validationProbe = dataRaw.Clone();

            Data validated =
                await parent.Route(
                    validationProbe,
                    "Validate"
                );

            if (validated == null)
            {
                return Data.Ack(
                    "Failure",
                    "Authorization failed."
                );
            }

            string user = validated.id;

            if (string.IsNullOrWhiteSpace(user))
            {
                return Data.Ack(
                    "Failure",
                    "Authorized user could not be resolved."
                );
            }

            Data filterNode =
                dataRaw.GetLeaf("GeneratePDF") ?? dataRaw;

            if (filterNode.value == null)
            {
                return Data.Ack(
                    "Failure",
                    "Statement filter is missing."
                );
            }

            string fromText =
                filterNode.value["Filter"]["From"]?.ToString() ?? "";

            string tillText =
                filterNode.value["Filter"]["Till"]?.ToString() ?? "";

            if (!DateTime.TryParseExact(
                    fromText,
                    "yyyy-MM-dd",
                    System.Globalization.CultureInfo.InvariantCulture,
                    System.Globalization.DateTimeStyles.None,
                    out DateTime from))
            {
                return Data.Ack(
                    "Failure",
                    "Invalid From date."
                );
            }

            if (!DateTime.TryParseExact(
                    tillText,
                    "yyyy-MM-dd",
                    System.Globalization.CultureInfo.InvariantCulture,
                    System.Globalization.DateTimeStyles.None,
                    out DateTime till))
            {
                return Data.Ack(
                    "Failure",
                    "Invalid Till date."
                );
            }

            if (from.Date > till.Date)
            {
                return Data.Ack(
                    "Failure",
                    "From date cannot be after Till date."
                );
            }

            dataRaw.watchDog?.Capture(
                $"OptiSpec/GeneratePDF: Reading Groups for {user}."
            );

            Data query =
                new Data(
                    user,
                    "User"
                );

            query.watchDog = dataRaw.watchDog;

            Data stored =
                await parent.Route(
                    query,
                    "ReadFromDB"
                );

            /*
             * An empty database result is still a valid statement result.
             * Use an empty Groups node so BuildPdf can generate the normal
             * "No transactions" document instead of returning an Ack without
             * media (which the frontend would download as a corrupt PDF).
             */
            Data Groups =
                stored?.GetByType("Device-Group") ??
                new Data("Device-Group", "Device-Group");

            Groups.watchDog = dataRaw.watchDog;

            List<GroupStatement> statementGroups =
                BuildStatement(
                    Groups,
                    from.Date,
                    till.Date
                );

            byte[]? logo =
                TryLoadLogo();

            byte[] pdf =
                BuildPdf(
                    user,
                    from.Date,
                    till.Date,
                    Groups,
                    statementGroups,
                    logo
                );

            string fileName =
                $"OptiSpec_Statement_{from:yyyy-MM-dd}_{till:yyyy-MM-dd}.pdf";

            Data response =
                Data.Ack(
                    "Success",
                    "Statement generated successfully."
                );

            response.value["FileName"] =
                fileName;

            response.value["From"] =
                from.ToString("yyyy-MM-dd");

            response.value["Till"] =
                till.ToString("yyyy-MM-dd");

            response.media =
                MSUO.Tools.MediaTools.MediaFactory.FromBytes(
                    pdf,
                    fileName,
                    MSUO.Tools.MediaTools.ContentType.PDF
                );

            dataRaw.watchDog?.Capture(
                $"OptiSpec/GeneratePDF: Generated {pdf.Length} PDF bytes."
            );

            return response;
        }
    }
}
}
