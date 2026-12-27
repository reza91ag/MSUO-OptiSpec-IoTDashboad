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
        private static List<GroupStatement> BuildStatement(
            Data Groups,
            DateTime from,
            DateTime till)
        {
            List<GroupStatement> result =
                new List<GroupStatement>();

            if (Groups.children == null)
                return result;

            foreach (Data Group in Groups.children.Values)
            {
                if (Group == null)
                    continue;

                GroupStatement statement =
                    new GroupStatement
                    {
                        Device_ID = ResolveGroupDevice_ID(Group)
                    };

                if (Group.children != null)
                {
                    foreach (Data entry in Group.children.Values)
                    {
                        if (entry == null ||
                            entry.value == null)
                        {
                            continue;
                        }

                        DateTime? date =
                            ParseEntryDate(
                                GetText(entry, "Date")
                            );

                        if (date == null)
                            continue;

                        if (date.Value.Date < from ||
                            date.Value.Date > till)
                        {
                            continue;
                        }

                        statement.Entries.Add(
                            new StatementEntry
                            {
                                Date = date.Value,

                                Device_ID = FirstNonEmpty(
                                    GetText(entry, "Device-ID"),
                                    entry.id
                                ),

                                Type = FirstNonEmpty(
                                    GetText(entry, "Type"),
                                    entry.type
                                ),

                                Group =
                                    GetText(entry, "Group"),

                                Computation_Type =
                                    GetText(entry, "Computation Type"),

                                Measurement =
                                    GetText(entry, "Measurement"),

                                
                            }
                        );
                    }
                }

                statement.Entries =
                    statement.Entries
                        .OrderBy(x => x.Date)
                        .ToList();

                if (statement.Entries.Count > 0)
                {
                    /*
                     * Resolve balances only for Groups that will actually
                     * appear in the statement. This prevents a missing rate
                     * on an otherwise empty Group from aborting generation
                     * of the no-transactions PDF.
                     */
                    string GroupComputation_Type =
                        FirstNonEmpty(
                            GetText(Group, "Computation Type"),
                            "EUR"
                        );

                    result.Add(statement);
                }
            }

            return result;
        }

        private static DateTime? ParseEntryDate(
            string? text)
        {
            if (string.IsNullOrWhiteSpace(text))
                return null;

            string[] formats =
            {
                "yyyy-MM-dd",
                "yyyy-MM-ddTHH:mm:ss",
                "yyyy-MM-ddTHH:mm:ss.fff",
                "dd.MM.yyyy",
                "dd/MM/yyyy",
                "MM/dd/yyyy"
            };

            if (DateTime.TryParseExact(
                    text,
                    formats,
                    System.Globalization.CultureInfo.InvariantCulture,
                    System.Globalization.DateTimeStyles.AllowWhiteSpaces,
                    out DateTime exact))
            {
                return exact;
            }

            if (DateTime.TryParse(
                    text,
                    System.Globalization.CultureInfo.InvariantCulture,
                    System.Globalization.DateTimeStyles.AllowWhiteSpaces,
                    out DateTime parsed))
            {
                return parsed;
            }

            return null;
        }

        private static string ResolveGroupDevice_ID(
            Data Group)
        {
            return FirstNonEmpty(
                GetText(Group, "Group"),
                GetText(Group, "GroupDevice_ID"),
                GetText(Group, "Device-ID"),
                Group.id
            );
        }
    }
}
}
