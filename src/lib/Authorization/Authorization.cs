using MSUO.Logic;

namespace OptiSpec
{
    internal sealed class Authorization
    {
        private readonly LogicSubTree subtree = new LogicSubTree();

        public Authorization()
        {
            this.subtree.SetRoot(new LogicNode("Authorization"));
            this.subtree.MountLogic(new SignUp(), "Authorization");
            this.subtree.MountLogic(new SignIn(), "Authorization");
            this.subtree.MountLogic(new ResetPassword(), "Authorization");
            this.subtree.MountLogic(new Validate(), "Authorization");
        }

        public LogicNode GetLogic()
        {
            return this.subtree.GetLogicModule();
        }
    }
}
