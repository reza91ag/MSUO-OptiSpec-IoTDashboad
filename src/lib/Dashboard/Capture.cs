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

public class Capture : LogicNode
{
    private Processor processor;

    public Capture()
    {
        this.id = "Capture";
    }

    public override async Task<Data> Execute(Data data)
    {
        try
        {
            base._sign(data);
            this.processor = new Processor(data, this);
            Data returnData = await this.processor.process();
            return returnData;
        }
        catch (Exception ex)
        {
            Console.WriteLine(ex.Message);
            return null;
        }
    }

    public class Processor
    {
        private Data dataRaw;
        private LogicNode parent;

        public Processor(Data data, LogicNode parent)
        {
            this.dataRaw = data;
            this.parent = parent;
        }
        public async Task<Data> process()
        {
           Data data = await this.parent.Route(dataRaw, "Validate");
            if (data == null)
                return null;
           data.watchDog?.Capture("OptiSpec/Capture: Resolving Capture data.");
           
            
           Data measurementData = await this.parent.Route(data.GetByType("Device"),"ForwardToEdge");
           if (measurementData == null)
                return null;
           data.GetByType("Entry").value["Measurement"] = measurementData?.value;
           return data; 
            
        }
    }
}
}
