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
        private sealed class GroupStatement
        {
            public string Device_ID { get; set; } = "";

            public string Balance { get; set; } = "";

            public List<StatementEntry> Entries { get; set; } =
                new List<StatementEntry>();
        }

        private sealed class StatementEntry
        {
            public DateTime Date { get; set; }

            public string Device_ID { get; set; } = "";

            public string Type { get; set; } = "";

            public string Group { get; set; } = "";

            public string Computation_Type { get; set; } = "";

            public string Measurement { get; set; } = "";

            public string Rate { get; set; } = "";
        }
    }
}
}
