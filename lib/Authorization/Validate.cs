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

public class Validate : LogicNode
{
    private Processor processor;

    public Validate()
    {
        this.id = "Validate";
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
            
           
            dataRaw =   dataRaw.FindValue("AuthToken");
            String claim = dataRaw.value["AuthToken"].ToString();
            Data readData = new Data ("","User");
            readData = await this.parent.Route(readData, "ReadFromDB");
            readData = readData.FindValue(claim);

            if (readData != null)
            {
                dataRaw.id = readData.id;
                return dataRaw;
            }
            else
                return null;
        }
    }
}
}
