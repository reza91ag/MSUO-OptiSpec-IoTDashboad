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

public class IoTConnectedNode : LogicNode
{
    private static readonly HttpClient client = new HttpClient();

    public IoTConnectedNode(string id)
    {
        this.id = id;
    }

    public override async Task<Data> Execute(Data data)
    {
        try
        {
            Data result = await SelfImposeLifecycle(data);

            if (result == null)
                return null;

            base._sign(result);
            return result;
        }
        catch (Exception ex)
        {
            data.watchDog?.Capture($"Connected node failed: {ex.Message}");
            return null;
        }
    }

    private async Task<Data> SelfImposeLifecycle(Data data)
    {
        data.watchDog?.Capture($"ConnectedNode {this.id}: starting active lifecycle");

        JsonObject payload = new JsonObject();

        
        payload["Data"] = MSUO.Tools.Serialize.PayloadFromDUP(data);

        Queue<string> metadataQ = new Queue<string>();
        Metadata metadata = new Metadata(data.id, metadataQ);

        payload["Metadata"] =
            MSUO.Tools.Serialize.PayloadFromMetadata(metadata);

        string targetUrl = data.value?["URL"]?.ToString();

        if (string.IsNullOrWhiteSpace(targetUrl))
        {
            data.watchDog?.Capture($"{this.id}: missing target URL.");
            return Data.Ack("Failure", "Target URL missing.");
        }

        HttpContext lifecycleContext =
            BuildLifecycleContext(payload);

        try{
        bool sent =
            await SendRequestAndInjectResponse(
                lifecycleContext,
                targetUrl,
                payload
                );

        if (!sent)
        {
            data.watchDog?.Capture($"{this.id}: outbound request failed.");
            data.watchDog?.fail();
            return null;
        }
        }catch(Exception ex)
        {
            data.watchDog.Capture($"Failed sending Request: {ex.InnerException.Message}");
            data.watchDog.fail();
            return Data.Ack("Failure",ex.InnerException.Message);
        }

        BaseEntity responseProcessor =
            new BaseEntity(lifecycleContext);

        bool success =
            await responseProcessor.Ingest();

        if (!success)
        {
            data.watchDog?.Capture($"{this.id}: response ingestion failed.");
            data.watchDog?.fail();
            return null;
        }

        lifecycleContext.Response.Body.Position = 0;

        using var reader =
            new StreamReader(lifecycleContext.Response.Body);

        string processedResponse =
            await reader.ReadToEndAsync();

        if (string.IsNullOrWhiteSpace(processedResponse))
        {
            data.watchDog?.Capture($"{this.id}: processed response empty.");
            return Data.Ack("Failure", "Processed response empty.");
        }

        JsonObject? responsePayload =
            JsonNode.Parse(processedResponse)?.AsObject();

        if (responsePayload == null)
        {
            data.watchDog?.Capture($"{this.id}: processed response null.");
            return Data.Ack("Failure", "Processed response null.");
        }

        data.watchDog?.Capture($"ConnectedNode {this.id}: active lifecycle completed");

        return MSUO.Tools.Deserialize.DUPFromPayload(responsePayload);
    }

    private HttpContext BuildLifecycleContext(JsonObject payload)
    {
        var context = new DefaultHttpContext();

        context.Request.Method = "POST";
        context.Request.Scheme = "https";
        context.Request.Host = new HostString("MSUO-ConntectedLogicNode");
        context.Request.ContentType = "application/json";

        context.Request.Headers["MSUO-ConntectedLogicNode-Active-Lifecycle"] = "true";
        context.Request.Headers["ConnectedNode"] = this.id;
        context.Request.Headers["Page"] = "";

        context.Response.Body = new MemoryStream();

        return context;
    }

    private async Task<bool> SendRequestAndInjectResponse(
        HttpContext lifecycleContext,
        string targetUrl,
        JsonObject payload)
    {
        string requestJson = payload.ToJsonString();

        using var request =
            new HttpRequestMessage(HttpMethod.Post, targetUrl);

        request.Content =
            new StringContent(requestJson, Encoding.UTF8, "application/json");

        request.Headers.Add("Page", "");
        request.Headers.Add("ConnectedNode", this.id);
        request.Headers.Add("MSUO-Active-Lifecycle", "true");

        HttpResponseMessage response =
            await client.SendAsync(request);

        if (!response.IsSuccessStatusCode)
            return false;

        string responseJson =
            await response.Content.ReadAsStringAsync();

        byte[] responseBytes =
            Encoding.UTF8.GetBytes(responseJson);

        lifecycleContext.Request.Body =
            new MemoryStream(responseBytes);

        lifecycleContext.Request.ContentLength =
            responseBytes.Length;

        lifecycleContext.Request.ContentType =
            "application/json";

        lifecycleContext.Request.Body.Position = 0;

        return true;
    }
}
}
