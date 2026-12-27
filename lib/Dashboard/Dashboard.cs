using MSUO.Logic;

namespace OptiSpec
{
    internal sealed class Dashboard
    {
        private readonly LogicSubTree subtree = new LogicSubTree();

        public Dashboard()
        {
            this.subtree.SetRoot(new LogicNode("Dashboard"));
            this.subtree.MountLogic(new UpdateDashboard(), "Dashboard");
            this.subtree.MountLogic(new GeneratePDF(), "Dashboard");
            this.subtree.MountLogic(new Capture(), "Dashboard");
            this.subtree.MountLogic(new IoTConnectedNode("ForwardToEdge"), "Dashboard");
        }

        public LogicNode GetLogic()
        {
            return this.subtree.GetLogicModule();
        }
    }
}
