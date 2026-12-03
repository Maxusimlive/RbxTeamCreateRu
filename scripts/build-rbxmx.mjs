import fs from 'node:fs';
import path from 'node:path';

const rootDir = path.resolve(import.meta.dirname, '..');
const pluginDir = path.join(rootDir, 'plugin');
const outFile = path.join(rootDir, 'RbxTeamCreateRu.rbxmx');

function escapeCdata(str) {
  return str.replace(/]]>/g, ']]]]><![CDATA[>');
}

const initSource = fs.readFileSync(path.join(pluginDir, 'init.server.lua'), 'utf8');
const networkSource = fs.readFileSync(path.join(pluginDir, 'Network.lua'), 'utf8');
const serializerSource = fs.readFileSync(path.join(pluginDir, 'Serializer.lua'), 'utf8');
const syncEngineSource = fs.readFileSync(path.join(pluginDir, 'SyncEngine.lua'), 'utf8');

const rbxmx = `<roblox xmlns:xmime="http://www.w3.org/2005/05/xmlmime" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xsi:noNamespaceSchemaLocation="http://www.roblox.com/roblox.xsd" version="4">
  <External>null</External>
  <External>nil</External>
  <Item class="Folder" referent="RBX0">
    <Properties>
      <string name="Name">RbxTeamCreateRu</string>
    </Properties>
    <Item class="Script" referent="RBX1">
      <Properties>
        <string name="Name">init</string>
        <token name="RunContext">3</token>
        <ProtectedString name="Source"><![CDATA[${escapeCdata(initSource)}]]></ProtectedString>
      </Properties>
      <Item class="ModuleScript" referent="RBX2">
        <Properties>
          <string name="Name">Network</string>
          <ProtectedString name="Source"><![CDATA[${escapeCdata(networkSource)}]]></ProtectedString>
        </Properties>
      </Item>
      <Item class="ModuleScript" referent="RBX3">
        <Properties>
          <string name="Name">Serializer</string>
          <ProtectedString name="Source"><![CDATA[${escapeCdata(serializerSource)}]]></ProtectedString>
        </Properties>
      </Item>
      <Item class="ModuleScript" referent="RBX4">
        <Properties>
          <string name="Name">SyncEngine</string>
          <ProtectedString name="Source"><![CDATA[${escapeCdata(syncEngineSource)}]]></ProtectedString>
        </Properties>
      </Item>
    </Item>
  </Item>
</roblox>
`;

fs.writeFileSync(outFile, rbxmx, 'utf8');
console.log('Generated:', outFile);
