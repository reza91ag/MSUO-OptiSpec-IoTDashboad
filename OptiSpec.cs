using MSUO.Logic;

namespace OptiSpec
{
    public sealed class OptiSpecApp : LogicSubTree
    {
        public OptiSpecApp()
        {
            this.SetRoot(new LogicNode("OptiSpec"));
            this.MountLogic(new Authorization().GetLogic(), "OptiSpec");
            this.MountLogic(new Dashboard().GetLogic(), "OptiSpec");
        }
    }
}
