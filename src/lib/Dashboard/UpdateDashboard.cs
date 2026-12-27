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

public class UpdateDashboard : LogicNode
{
    private Processor processor;

    public UpdateDashboard()
    {
        this.id = "UpdateDashboard";
    }

    public override async Task<Data> Execute(Data data)
    {
        try
        {
            this.processor = new Processor(data, this);
            Data returnData = await this.processor.process();
            base._sign(returnData);
            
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
            dataRaw.watchDog?.Capture("OptiSpec/UpdateDashboard: Resolving dashboard update request.");
            Data userDataIncoming = await this.parent.Route(dataRaw, "Validate");
            if (userDataIncoming == null) 
                return null;
            dataRaw.watchDog?.Capture("OptiSpec/UpdateDashboard: User validated successfully.");   
            string user = userDataIncoming.GetByType("User").id;
            Data userData = await this.parent.Route(new Data (user, "User"),"ReadFromDB");
            
            userData.watchDog = userDataIncoming.watchDog;            
            
            dataRaw.watchDog?.Capture("OptiSpec/UpdateDashboard: Resolving dashboard update command.");
            string command = userDataIncoming.FindValue("Command")?.value["Command"]?.ToString();            
            if (command == "Add"  || command == "Replace"){
                dataRaw.watchDog?.Capture("OptiSpec/UpdateDashboard: Adding or replacing dashboard data.");
                userData.Add(userDataIncoming);
               
               dataRaw.watchDog?.Capture("OptiSpec/UpdateDashboard: Calculating updated dashboard table.");
               
               dataRaw.watchDog?.Capture("OptiSpec/UpdateDashboard: Persisting updated dashboard data.");
               this.parent.Route(userData, "PersistToDB");                   
            }    
            else if (command == "Remove")
            {
            dataRaw.watchDog?.Capture("OptiSpec/UpdateDashboard: Removing dashboard data.");
            int removeCount = userData.Remove(userDataIncoming.GetByType("Device-Group"), false);
            dataRaw.watchDog?.Capture("OptiSpec/UpdateDashboard: Calculating updated dashboard table.");
            dataRaw.watchDog?.Capture("OptiSpec/UpdateDashboard: Persisting updated dashboard data.");   
            this.parent.Route(userData,"HardPersistToDB");   
                
                
            }
                dataRaw.watchDog?.Capture("OptiSpec/UpdateDashboard: Resolving dashboard data for response.");
                Data dashboard = userData.GetByType("Page");
                if (dashboard != null){
                    
                
                dashboard.value["User"] = user;
                dashboard.value["Response"] = "Success";
                dataRaw.watchDog?.Capture("OptiSpec/UpdateDashboard: Dashboard data resolved successfully.");      
                return dashboard;}               
             
            else{
               dataRaw.watchDog?.Capture("OptiSpec/UpdateDashboard: Dashboard data resolved successfully.");
               Data returnData =
                              new Data ("Dashboard","Page", new JsonObject {["User"] = user, ["Response"] = "Success"});
                return returnData;
            } }             
        
        private void Purge(Data table)
        {
             var keys = table.children.Keys.ToList();   // materialise so we can index

for (int i = 0; i < keys.Count; i++)
{
    Data Group = table.children[keys[i]];

    if (Group.children == null)
    {
        table.children.RemoveChild(Group);
        i = 0;                              
        }
    }   
}
        } 
}
}
