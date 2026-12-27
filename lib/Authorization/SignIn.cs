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

public class SignIn : LogicNode
{
    //private attribute;
public class Processor
    {
            
            private Data signInDataRaw;
            private LogicNode parent;           
            public Processor(Data data, LogicNode parent)
            {
                this.signInDataRaw = data;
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
    signInDataRaw.watchDog?.Capture("OptiSpec/SignIn: Resolving SignIn data.");
    Data readData = signInDataRaw.GetLeaf("SignIn");
    string email = readData.value["E-Mail"]?.ToString() ?? "";         
    string password = readData.value["Password"]?.ToString() ?? "";         
    
    
    readData.id = email;
    readData.type = "User";
    readData.value = null;

    // Fetch user from DB
    signInDataRaw.watchDog?.Capture("OptiSpec/SignIn: Routing user lookup to ReadFromDB.");
    readData = await parent.Route(readData, "ReadFromDB");
    signInDataRaw.watchDog?.Capture("OptiSpec/SignIn: Resolving stored password hash.");
    Data targetData = readData.FindValue("HashedPassword");
    if (targetData != null && targetData.value != null && targetData.value.ContainsKey("HashedPassword"))
    {
        string storedHash = targetData.value["HashedPassword"]!.ToString();
        var hasher = new PasswordHasher<string>();
        
        // Use VerifyHashedPassword instead of HashPassword + Equals
        signInDataRaw.watchDog?.Capture("OptiSpec/SignIn: Verifying supplied password.");
        var result = hasher.VerifyHashedPassword(email, storedHash, password);

        if (result != PasswordVerificationResult.Failed)
        {
            // Login successful: generate single-session token
            signInDataRaw.watchDog?.Capture("OptiSpec/SignIn: Credentials valid; generating authentication token.");
            string token = generateToken(readData.GetLeaf(email));
            // Save/overwrite the single active token on the user node in DB
            signInDataRaw.watchDog?.Capture("OptiSpec/SignIn: Routing authentication state to PersistToDB.");
            
            await parent.Route(readData, "PersistToDB");
            Data returnData = Data.Ack("Success", "Logged in successfully.");
            returnData.value["AuthToken"] = token;
            
            return returnData;
        }
        else
        {
            signInDataRaw.watchDog?.Capture("OptiSpec/SignIn: Sign-in rejected; invalid credentials.");
            return Data.Ack("Failure", "Invalid email or password.");
        }
    }
        else
        {
            signInDataRaw.watchDog?.Capture("OptiSpec/SignIn: Sign-in rejected; user does not exist.");
            return Data.Ack("Failure", "User does not exist.");
        }
    }
}    
private Processor processor;
    

    
    public SignIn()
    {
        this.id = "SignIn";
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
