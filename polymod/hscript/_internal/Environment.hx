package polymod.hscript._internal;

import polymod.hscript._internal.Expr;
import polymod.util.ThreadSafety.SafeMap;
import polymod.util.Util;

using Lambda;
using StringTools;

@:access(polymod.hscript._internal.Interp)
@:access(polymod.hscript._internal.PolymodScriptClass)
class Environment
{
  /**
   * The main instance of this environment.
   * Incase people want to instantiate their own environment, they can use the constructor.
   */
  public static var instance(get, never):Environment;

  static function get_instance():Environment
  {
    if (_instance == null)
      _instance = new Environment();

    return _instance;
  }

  static var _instance:Environment;

  /**
   * Changes when the registry (the declared scripted types and more) changes.
   * Compare with the lookup stamp to ensure any local chaches stay up-to-date.
   */
  public var registryStamp:Int = 0;

  /**
   * The origin each scripted class was parsed from, like `hscriptClass(scripts/foo.hxc)`.
   */
  final scriptClassOrigins:Map<String, String> = new Map<String, String>();

  /**
   * Internal mapping of all scripted classes that have been declared after passing.
   */
  public final _scriptClassDescriptors:SafeMap<ClassDecl> = new SafeMap<ClassDecl>();

  /**
   * Internal mapping of all scripted interfaces that have been declared after passing.
   */
  public final _scriptInterfaceDescriptors:SafeMap<InterfaceDecl> = new SafeMap<InterfaceDecl>();

  /**
   * Internal mapping of all scripted enums that have been declared after passing.
   */
  public final _scriptEnumDescriptors:SafeMap<EnumDecl> = new SafeMap<EnumDecl>();

  /**
   * Internal mapping of all scripted typedefs that have been declared after passing.
   */
  public final _scriptTypedefs:Map<String, Bool> = new Map<String, Bool>();

  /**
   * Mapping of all type imports from scripted `import.hxc` files.
   */
  final _scriptClassImports:SafeMap<Array<ClassImport>> = new SafeMap<Array<ClassImport>>();

  /**
   * Mapping of all using imports from scripted `import.hxc` files.
   */
  final _scriptClassUsings:SafeMap<Array<ClassImport>> = new SafeMap<Array<ClassImport>>();

  /**
   * All fields with the `@:persistent` metadata and their associated values
   * Mapped based on the scripted class they originate from.
   */
  final _scriptPersistentFields:SafeMap<Map<String, Dynamic>> = new SafeMap<Map<String, Dynamic>>();


  public function new()
  {

  }

  public function clearAllDescriptors():Void
  {
    // Save all static fields with the `@:persistent` metadata.
    storePersistentStaticFields();

    // Clear the script class descriptors.
    _scriptClassDescriptors.clear();
    scriptClassOrigins.clear();

    // We clear this field so it later re-generates when validating imports.
    @:privateAccess
    PolymodScriptClass._scriptClassesByPackage = null;

    // This needs to be cleared since the scripted interface data could be outdated. Will be later re-populated.
    @:privateAccess
    {
      PolymodScriptClass._classesExtendingInterfaces?.clear();
      PolymodScriptClass._classesExtendingInterfaces = null;
    }

    // Do this first since scripted interfaces are checked through their scripted decls.
    PolymodStaticInterfaceReference.clearScriptedInterfaces();
    _scriptInterfaceDescriptors.clear();

    // Clear the script enums.
    PolymodEnum.clearScriptedEnums();
    _scriptEnumDescriptors.clear();

    // Clear typedefs.
    _scriptTypedefs.clear();

    // Also clear the imports from the import.hxc files.
    _scriptClassImports.clear();
    _scriptClassUsings.clear();

    registryStamp++;
  }

  /**
   * Retrieves the declaration of a scripted class through the given `name`.
   */
  public inline function findScriptClassDescriptor(name:String)
  {
    return _scriptClassDescriptors.get(name);
  }

  /**
   * Retrieves the declaration of a scripted interface through the given `name`.
   */
  public inline function findScriptInterfaceDescriptor(name:String)
  {
    return _scriptInterfaceDescriptors.get(name);
  }

  /**
   * Retrieves the declaration of a scripted enum through the given `name`.
   */
  public inline function findScriptEnumDescriptor(name:String)
  {
    return _scriptEnumDescriptors.get(name);
  }

  /**
   * Registers the given declaration for a scripted class type into the registry.
   * @param c The class declaration to be registered.
   */
  function registerScriptClass(c:ClassDecl)
  {
    var name = Util.getFullyQualifiedName(c);

    if (checkDuplicate(name)) return;

    Polymod.debug('Registering scripted class $name');
    _scriptClassDescriptors.set(name, c);
    registryStamp++;
    registerScriptClassBlacklist(c);
    Interp.registerDeprecatedFields(name);
  }

  /**
   * Registers the given declaration for a scripted interface type into the registry.
   * @param i The interface declaration to be registered.
   */
  function registerScriptInterface(i:InterfaceDecl)
  {
    var name:String = Util.getFullyQualifiedName(i);

    if (checkDuplicate(name)) return;

    Polymod.debug('Registering scripted interface $name');
    _scriptInterfaceDescriptors.set(name, i);
    registryStamp++;
    Interp.registerDeprecatedFields(name);
  }

  /**
   * Registers the given declaration for a scripted enum type into the registry.
   * @param e The enum declaration to be registered.
   */
  function registerScriptEnum(e:EnumDecl)
  {
    var name:String = Util.getFullyQualifiedName(e);

    if (checkDuplicate(name)) return;

    Polymod.debug('Registering scripted enum $name');
    _scriptEnumDescriptors.set(name, e);
    registryStamp++;
    Interp.registerDeprecatedFields(name);
  }

  /**
   * Given a class declaration, fetches all fields with the `@:unreflective` metadata and adds it to the script class blacklist.
   * @param cls The class declaration.
   */
  function registerScriptClassBlacklist(cls:ClassDecl):Void
  {
    var clsName:String = Util.getFullyQualifiedName(cls);
    if (cls.meta.length > 0 && cls.meta.findIndex((m) -> return m.name == ':unreflective') != -1)
    {
      Polymod.blacklistScriptClassImport(clsName);
    }

    // Filter fields to see which have the `@:unreflective` metadata.
    var staticFields:Array<String> = [for (field in cls.staticFields.filter(
      (f) -> f.meta.length > 0 && f.meta.findIndex((m) -> return m.name == ':unreflective') != -1)) field.name];
    var instanceFields:Array<String> = [for (field in cls.fields.filter(
      (f) -> f.meta.length > 0 && f.meta.findIndex((m) -> return m.name == ':unreflective') != -1)) field.name];

    if (staticFields.length > 0) Polymod.blacklistScriptClassStaticFields(clsName, staticFields);

    if (instanceFields.length > 0) Polymod.blacklistScriptClassInstanceFields(clsName, instanceFields);
  }

  /**
   * Removes the given scripted class declaration from the registry.
   * @param path The path to the scripted class declaration to remove.
   */
  public function removeScriptClass(path:String):Void
  {
    _scriptClassDescriptors.remove(path);
    registryStamp++;
  }

  /**
   * Removes the given scripted interface declaration from the registry.
   * @param path The path to the scripted interface declaration to remove.
   */
  public function removeScriptInterface(path:String):Void
  {
    _scriptInterfaceDescriptors.remove(path);
    registryStamp++;
  }

  /**
   * Removes the given scripted enum declaration from the registry.
   * @param path The path to the scripted enum declaration to remove.
   */
  public function removeScriptEnum(path:String):Void
  {
    _scriptEnumDescriptors.remove(path);
    registryStamp++;
  }

  /**
   * Removes the given scripted enum declaration from the registry.
   * @param path The path to the scripted typedef to remove.
   */
  public function removeScriptTypedef(path:String):Void
  {
    _scriptTypedefs.remove(path);
    registryStamp++;
  }

  /**
   * Checks whether the given scripted class exists.
   */
  public inline function scriptClassExists(path:String):Bool
  {
    return _scriptClassDescriptors.exists(path);
  }

  /**
   * Checks whether the given scripted interface exists.
   */
  public inline function scriptInterfaceExists(path:String):Bool
  {
    return _scriptInterfaceDescriptors.exists(path);
  }

  /**
   * Checks whether the given scripted interface exists.
   */
  public inline function scriptEnumExists(path:String):Bool
  {
    return _scriptEnumDescriptors.exists(path);
  }

  public inline function scriptTypedefExists(path):Bool
  {
    return _scriptTypedefs.exists(path);
  }

  /**
   * Saves the values of every field with the `@:persistent` before the registry gets cleared.
   */
  public function storePersistentStaticFields():Void
  {
    for (key => decl in _scriptClassDescriptors)
    {
      var persistentFields:Null<Map<String, Dynamic>> = null;

      var persistentFieldDecls:Array<FieldDecl> = decl.staticFields.filter(
        (f) -> f.meta.length > 0 && (f.meta.findIndex((m) -> m.name == ':persistent') != -1)
      );
      for (field in persistentFieldDecls)
      {
        switch (field.kind)
        {
          case KVar(v):
            if (
              v.set != null
              && (v.set == 'never' || v.set == 'set' && v.get != null && v.get == 'get')
              && field.meta.findIndex((m) -> m.name == ':isVar') == -1
            ) continue;

            // Getting the static field with getScriptClassStaticField can call the initializer for unaccessed fields.
            // If this throws an error, it can cause other values to not be saved.

            // Read the stored value directly.
            var prefixedName:String = '$key#${field.name}';
            // if (!this.variables.exists(prefixedName)) continue;

            persistentFields ??= new Map<String, Dynamic>();
            persistentFields.set(field.name, PolymodScriptClass.scriptInterp.variables.get(prefixedName));
          default:
            // Don't save functions.
        }
      }

      if (persistentFields != null) _scriptPersistentFields.set(key, persistentFields);
    }
  }

  /**
   * On scripted reloaded, iterates through each field with the `@:persistent` and assigns their stored value.
   */
  public function reloadPersistentStaticFields():Void
  {
    for (key => fieldVal in _scriptPersistentFields)
    {
      if (!scriptClassExists(key)) continue;

      var decl:ClassDecl = findScriptClassDescriptor(key);
      for (name => v in fieldVal)
      {
        var persistentField:Null<FieldDecl> = decl.staticFields.find((f) -> f.name == name && (f.meta.findIndex((m) -> m.name == ':persistent') != -1));
        if (persistentField != null)
        {
          // Save the field value, we manually set the variables map to avoid calling accessors.
          PolymodScriptClass.scriptInterp.variables.set('$key#$name', v);
        }
      }
    }
    _scriptPersistentFields.clear();
  }

  /**
   * Checks to see if the given `name` is already a type within the registry.
   * @return `true` if it already exists.
   */
  function checkDuplicate(name:String):Bool
  {
    var foundType:String = null;
    if (scriptClassExists(name))
    {
      foundType = 'scripted class';
    }
    else if (scriptInterfaceExists(name))
    {
      foundType = 'scripted interface';
    }
    else if (PolymodScriptClass.interfaceImpls.exists(name))
    {
      foundType = 'interface';
    }
    else if (scriptEnumExists(name))
    {
      foundType = 'enum';
    }

    if (foundType != null)
    {
      Polymod.error(
        SCRIPTED_CLASS_ALREADY_REGISTERED,
        'A $foundType with the fully qualified name "$name" has already been defined. Please change the name or the package to ensure uniqueness.',
        SCRIPT_RUNTIME
      );
      return true;
    }

    return false;
  }
}
