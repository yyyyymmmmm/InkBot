from pathlib import Path
import sys,shutil
sys.path.insert(0,str(Path(__file__).parent/'deps'))
from ds_store import DSStore
from mac_alias import Alias
root=Path(sys.argv[1]);assert root.is_mount() and root.name=='InkBot'
if len(sys.argv)==2:
 (root/'.background').mkdir(exist_ok=True);f=root/'.background/background.tiff';shutil.copy2(Path(__file__).with_name('background.tiff'),f)
 (root/'Applications').symlink_to('/Applications')
 with DSStore.open(str(root/'.DS_Store'),'w+') as d:
  d['.']['vSrn']=('long',1);d['.']['ICVO']=('bool',True)
  d['.']['bwsp']={'ShowStatusBar':False,'ShowToolbar':False,'ShowTabView':False,'ShowPathbar':False,'ShowSidebar':False,'WindowBounds':'{{220, 160}, {680, 378}}','ContainerShowSidebar':False,'SidebarWidth':0}
  d['.']['icvp']=dict(viewOptionsVersion=1,backgroundType=2,backgroundImageAlias=Alias.for_file(str(f)).to_bytes(),gridOffsetX=0.,gridOffsetY=0.,gridSpacing=100.,arrangeBy='none',showIconPreview=True,showItemInfo=False,labelOnBottom=True,textSize=14.,iconSize=128.,scrollPositionX=0.,scrollPositionY=0.)
  d['.']['icvl']=('type',b'icnv');d['InkBot.app']['Iloc']=(162,131);d['Applications']['Iloc']=(517,131)
with DSStore.open(str(root/'.DS_Store'),'r') as d:
 print(d['.']['bwsp']['WindowBounds'],d['.']['icvp']['iconSize'],d['InkBot.app']['Iloc'],d['Applications']['Iloc']);assert (root/'Applications').resolve()==Path('/Applications');assert (root/'.background/background.tiff').is_file()
