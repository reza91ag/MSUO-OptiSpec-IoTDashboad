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

public class SignUp : LogicNode
{
    //private attribute;
     public class Processor
    {
            
            private Data signUpDataRaw;
            private LogicNode parent;           
            public Processor(Data data, LogicNode parent)
            {
                this.signUpDataRaw = data;
                this.parent = parent;               
            }
            private string generateToken(Data userNode)
        {
    // 1. Generate a cryptographically secure 64-character random token
        byte[] randomBytes = new byte[32];
        using (var rng = System.Security.Cryptography.RandomNumberGenerator.Create())
        {
            rng.GetBytes(randomBytes);
        }
        string rawToken = Convert.ToBase64String(randomBytes)
        .TrimEnd('=')
        .Replace('+', '-')
        .Replace('/', '_');

    // 2. Ensure value JsonObject exists on the Data node
    userNode.value ??= new System.Text.Json.Nodes.JsonObject();

    // 3. Attach token and optional timestamp metadata
    userNode.value["AuthToken"] = rawToken;
    userNode.value["LastLogin"] = DateTime.UtcNow.ToString("o");
    return rawToken;
}       
    public async Task<Data> process()
    {
            signUpDataRaw.watchDog?.Capture("OptiSpec/SignUp: Resolving SignUp data.");
            Data readData = signUpDataRaw.GetLeaf("SignUp");
            
              string email = readData.value["E-Mail"].ToString();            
              string password = readData.value["Password"].ToString();            
              
              readData.watchDog = signUpDataRaw.watchDog;
              readData.id = email;
              readData.type = "User";
              readData.value = null;

              signUpDataRaw.watchDog?.Capture("OptiSpec/SignUp: Routing user lookup to ReadFromDB.");
              readData = await parent.Route(readData, "ReadFromDB");
              Data writeData = null;
              if (readData == null)
              {
              signUpDataRaw.watchDog?.Capture("OptiSpec/SignUp: User not found; creating user data.");
              writeData = new Data (email,"User");
              writeData.watchDog = signUpDataRaw.watchDog;
              signUpDataRaw.watchDog?.Capture("OptiSpec/SignUp: Hashing password.");
              var hasher = new PasswordHasher<string>();
                string hashedPassword = hasher.HashPassword(email
                , password);
                writeData.value["HashedPassword"] = hashedPassword;
               
                signUpDataRaw.watchDog?.Capture("OptiSpec/SignUp: Generating authentication token.");
                string token = generateToken(writeData);
                writeData.value["AuthToken"] = token;
                signUpDataRaw.watchDog?.Capture("OptiSpec/SignUp: Routing new user to PersistToDB.");
                Data appData = new Data ("OptiSpec","App");
                appData.watchDog = writeData.watchDog;
                appData.children["App"] = writeData;
                writeData = appData;           
    
    
                writeData = await parent.Route(writeData,"PersistToDB"); 
                writeData.value = new JsonObject
                {
                    ["Message"] = $"{email} registered successfully!",
                    ["AuthToken"] = token
                };   
              }
              else
                {
                    signUpDataRaw.watchDog?.Capture("OptiSpec/SignUp: Sign-up rejected; user already exists.");
                    writeData = Data.Ack("Failure", "A user with this email already exists!");
                }
                return writeData; 
            } 
    }
    private Processor processor;   
    public SignUp()
    {
        this.id = "SignUp";     
    }
    public override async Task<Data> Execute(Data data)
    {
        try
        {
            //writeNode Logic
            
            base._sign(data);
            this.processor = new Processor(data, this);   
            Data returnData =  await this.processor.process();
            return returnData;
        }
        catch(Exception ex)
        {
            Console.WriteLine(ex.Message);

            return null;
        }
    }
}
}
