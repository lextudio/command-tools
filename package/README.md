# LeXtudio.CommandTools

The usual commands of a shell, and git, for places where no program is installed. The package has a folder for each platform, complete in itself:

| Folder | Content | State |
|---|---|---|
| `browser/` | coreutils, `grep`, `find`, `sed`, `diff` and `cmp` of [uutils](https://github.com/uutils), and [git](https://git-scm.com), as WebAssembly for a worker | there |
| `android/` | [git](https://git-scm.com), [curl](https://curl.se), [ripgrep](https://github.com/BurntSushi/ripgrep) and [jq](https://jqlang.org) as programs for 64-bit ARM | there |
| `ios/` | a git that runs in the application, on [libgit2](https://libgit2.org); in `tests/` the same for a desktop | there |

Nothing is copied into a project by itself. In a project of a platform, `$(CommandToolsFolder)` is that platform's folder; a library for all platforms sets
`<CommandToolsPlatform>` to `browser`, `android` or `ios`, and a test project on a desktop for the library of iOS to `ios-tests`. For example:

```xml
<Target Name="CopyCommands" AfterTargets="Publish">
  <ItemGroup>
    <CommandFile Include="$(CommandToolsFolder)**" />
  </ItemGroup>
  <Copy SourceFiles="@(CommandFile)" DestinationFiles="@(CommandFile->'$(PublishDir)wwwroot/commands/%(RecursiveDir)%(Filename)%(Extension)')" />
</Target>
```

How the files are used is described [in the repository](https://github.com/lextudio/command-tools): [browser](https://github.com/lextudio/command-tools/blob/master/web/README.md), [Android](https://github.com/lextudio/command-tools/blob/master/android/README.md), [iOS](https://github.com/lextudio/command-tools/blob/master/ios/README.md).

Each part has its own license: see `LICENSES.md`. `licenses.json` and `THIRD-PARTY-NOTICES` in the folder of a platform have the details.
