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
using QuestPDF.Fluent;
using QuestPDF.Helpers;
using QuestPDF.Infrastructure;
using MSUO.Tools.Diagnostics;
using System.Text;
using Microsoft.AspNetCore.Http;

public partial class GeneratePDF
{
    public partial class Processor
    {
        private static byte[] BuildPdf(
            string user,
            DateTime from,
            DateTime till,
            Data Groups,
            List<GroupStatement> statementGroups,
            byte[]? logo)
        {
            QuestPDF.Settings.License =
                LicenseType.Community;

            QuestPDF.Fluent.Document document =
                QuestPDF.Fluent.Document.Create(document =>
                {
                    document.Page(page =>
                    {
                        page.Size(PageSizes.A4);

                        page.Margin(32);

                        page.DefaultTextStyle(
                            x => x
                                .FontSize(9)
                                .FontFamily("Arial")
                        );

                        page.Header().Element(header =>
                        {
                            header.Column(column =>
                            {
                                column.Item().Row(row =>
                                {
                                    row.RelativeItem().Column(left =>
                                    {
                                        if (logo != null &&
                                            logo.Length > 0)
                                        {
                                            left.Item()
                                                .Width(145)
                                                .Height(48)
                                                .Image(logo)
                                                .FitArea();
                                        }
                                        else
                                        {
                                            left.Item()
                                                .Text("OptiSpec™")
                                                .FontSize(22)
                                                .Bold();
                                        }

                                        left.Item()
                                            .PaddingTop(4)
                                            .Text(
                                                "Summary"
                                            )
                                            .FontSize(11);
                                    });

                                    row.ConstantItem(220)
                                        .AlignRight()
                                        .Column(right =>
                                        {
                                            right.Item()
                                                .AlignRight()
                                                .Text(
                                                    "Report period"
                                                )
                                                .FontSize(8);

                                            right.Item()
                                                .AlignRight()
                                                .Text(
                                                    $"{from:dd MMM yyyy} — {till:dd MMM yyyy}"
                                                )
                                                .FontSize(11)
                                                .Bold();

                                            right.Item()
                                                .PaddingTop(5)
                                                .AlignRight()
                                                .Text(user)
                                                .FontSize(8);
                                        });
                                });

                                column.Item()
                                    .PaddingTop(12)
                                    .LineHorizontal(1);
                            });
                        });

                        page.Content()
                            .PaddingVertical(18)
                            .Column(column =>
                            {
                                column.Spacing(14);

                                column.Item()
                                    .Background("#F3F4F6")
                                    .Padding(12)
                                    .Row(row =>
                                    {
                                        row.RelativeItem()
                                            .Column(c =>
                                            {
                                                c.Item()
                                                    .Text("User")
                                                    .FontSize(7);

                                                c.Item()
                                                    .Text(user)
                                                    .FontSize(10)
                                                    .Bold();
                                            });

                                        row.RelativeItem()
                                            .Column(c =>
                                            {
                                                c.Item()
                                                    .Text("PERIOD")
                                                    .FontSize(7);

                                                c.Item()
                                                    .Text(
                                                        $"{from:yyyy-MM-dd} to {till:yyyy-MM-dd}"
                                                    )
                                                    .FontSize(10)
                                                    .Bold();
                                            });

                                            
                                    });

                                if (statementGroups.Count == 0)
                                {
                                    column.Item()
                                        .PaddingVertical(35)
                                        .AlignCenter()
                                        .Text(
                                            "No measurements were recorded in the selected period."
                                        )
                                        .FontSize(11);
                                }

                                foreach (
                                    GroupStatement Group
                                    in statementGroups)
                                {
                                    column.Item()
                                        .PaddingTop(4)
                                        .Row(row =>
                                        {
                                            row.RelativeItem()
                                                .Text(Group.Device_ID)
                                                .FontSize(12)
                                                .Bold();

                                            row.ConstantItem(190)
                                                .AlignRight()
                                                .Text(
                                                    $"Balance  {Group.Balance}"
                                                )
                                                .FontSize(10)
                                                .Bold();
                                        });

                                    column.Item()
                                        .Table(table =>
                                        {
                                            table.ColumnsDefinition(columns =>
                                            {
                                                columns.ConstantColumn(68);
                                                columns.RelativeColumn(2.1f);
                                                columns.ConstantColumn(54);
                                                columns.ConstantColumn(54);
                                                columns.RelativeColumn(1.15f);
                                                columns.RelativeColumn(1.15f);
                                            });

                                            table.Header(header =>
                                            {
                                                HeaderCell(
                                                    header.Cell(),
                                                    "Date"
                                                );

                                                HeaderCell(
                                                    header.Cell(),
                                                    "Description"
                                                );

                                                HeaderCell(
                                                    header.Cell(),
                                                    "Type"
                                                );

                                                HeaderCell(
                                                    header.Cell(),
                                                    "Computation Type"
                                                );

                                                HeaderCell(
                                                    header.Cell(),
                                                    "Measurement",
                                                    alignRight: true
                                                );

                                                
                                            });

                                            foreach (
                                                StatementEntry entry
                                                in Group.Entries)
                                            {
                                                BodyCell(
                                                    table.Cell(),
                                                    entry.Date.ToString(
                                                        "yyyy-MM-dd"
                                                    )
                                                );

                                                BodyCell(
                                                    table.Cell(),
                                                    entry.Group
                                                );

                                                BodyCell(
                                                    table.Cell(),
                                                    entry.Type
                                                );

                                                BodyCell(
                                                    table.Cell(),
                                                    entry.Computation_Type
                                                );

                                                BodyCell(
                                                    table.Cell(),
                                                    FormatNumber(entry.Measurement),
                                                    alignRight: true
                                                );

                                                
                                            }
                                        });
                                }

                                column.Item()
                                    .PaddingTop(8)
                                    .LineHorizontal(0.5f);

                                column.Item()
                                    .Text(
                                        "This report was generated electronically by OptiSpec IoT-Dashboard."
                                    )
                                    .FontSize(7);
                            });

                        page.Footer()
                            .Row(row =>
                            {
                                row.RelativeItem()
                                    .Text(
                                        $"Generated {DateTime.UtcNow:yyyy-MM-dd HH:mm} UTC"
                                    )
                                    .FontSize(7);

                                row.RelativeItem()
                                    .AlignRight()
                                    .Text(text =>
                                    {
                                        text.Span("Page ")
                                            .FontSize(7);

                                        text.CurrentPageNumber()
                                            .FontSize(7);

                                        text.Span(" of ")
                                            .FontSize(7);

                                        text.TotalPages()
                                            .FontSize(7);
                                    });
                            });
                    });
                });

            return document.GeneratePdf();
        }

        private static void HeaderCell(
            IContainer cell,
            string text,
            bool alignRight = false)
        {
            IContainer content = cell
                .Background("#E5E7EB")
                .BorderBottom(1)
                .PaddingVertical(6)
                .PaddingHorizontal(5);

            if (alignRight)
            {
                content = content.AlignRight();
            }

            content.Text(text)
                .FontSize(7)
                .Bold();
        }

        private static void BodyCell(
            IContainer cell,
            string text,
            bool alignRight = false)
        {
            IContainer content =
                cell
                    .BorderBottom(0.5f)
                    .BorderColor("#E5E7EB")
                    .PaddingVertical(6)
                    .PaddingHorizontal(5);

            if (alignRight)
            {
                content =
                    content.AlignRight();
            }

            content
                .Text(text ?? "")
                .FontSize(8);
        }
    }
}
}
