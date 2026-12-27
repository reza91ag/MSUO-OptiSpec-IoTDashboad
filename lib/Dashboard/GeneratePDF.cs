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

public partial class GeneratePDF : LogicNode
{
    private Processor processor;

    public GeneratePDF()
    {
        this.id = "GeneratePDF";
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
                $"OptiSpec/GeneratePDF: Unhandled failure: {ex.Message}"
            );

            data.watchDog?.fail();
            Console.WriteLine(ex.Message);
            return null;
        }
    }
}
}
